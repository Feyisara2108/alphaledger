// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

// a token that calls back into the vault in the middle of a transfer
contract ReentrantToken is MockERC20 {
    AlphaLedgerHook public target;
    bytes4 public caught;

    constructor() MockERC20("Evil", "EVIL", 18) {}

    function arm(AlphaLedgerHook _target) external {
        target = _target;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (address(target) != address(0)) {
            AlphaLedgerHook t = target;
            target = AlphaLedgerHook(address(0));
            try t.deposit(1e18, 1e18) {}
            catch (bytes memory reason) {
                caught = bytes4(reason);
            }
        }
        return super.transferFrom(from, to, amount);
    }
}

contract AttacksTest is AlphaLedgerFixture {
    address attacker = makeAddr("attacker");
    address victim = makeAddr("victim");

    function setUp() public override {
        super.setUp();
        _fund(attacker, 1000e18);
        _fund(victim, 1000e18);
    }

    function test_hookCallbacksOnlyFromPoolManager() public {
        IPoolManager.SwapParams memory params =
            IPoolManager.SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: 0});

        vm.startPrank(attacker);
        vm.expectRevert(AlphaLedgerHook.NotPoolManager.selector);
        hook.beforeSwap(attacker, key, params, ZERO_BYTES);

        vm.expectRevert(AlphaLedgerHook.NotPoolManager.selector);
        hook.unlockCallback(abi.encode(int24(-600), int24(600), int256(-1e18)));
        vm.stopPrank();
    }

    function test_curatorCannotWithdrawLPFunds() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);

        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.InsufficientShares.selector);
        hook.withdraw(1);
    }

    function test_cannotWithdrawMoreThanOwned() public {
        vm.prank(victim);
        uint256 shares = hook.deposit(10e18, 10e18);

        vm.prank(victim);
        vm.expectRevert(AlphaLedgerHook.InsufficientShares.selector);
        hook.withdraw(shares + 1);
    }

    // classic vault inflation: tiny first deposit, huge donation, hope the next depositor rounds to zero
    function test_donationInflationDoesNotStealDeposits() public {
        vm.startPrank(attacker);
        hook.deposit(1e15, 1e15);
        MockERC20(Currency.unwrap(currency0)).transfer(address(hook), 100e18);
        MockERC20(Currency.unwrap(currency1)).transfer(address(hook), 100e18);
        vm.stopPrank();

        vm.startPrank(victim);
        uint256 shares = hook.deposit(10e18, 10e18);
        (uint256 out0, uint256 out1) = hook.withdraw(shares);
        vm.stopPrank();

        assertGt(shares, 0);
        assertGe(out0 + out1, 19.98e18, "victim keeps >= 99.9% of the deposit");
    }

    // LP actions settle the curator's window but can never mint the curator a fee
    function test_lpActivityCannotFarmCuratorFees() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);

        for (uint256 i; i < 5; i++) {
            _oscillate(2, 0.1e18);
            vm.prank(attacker);
            hook.deposit(1e17, 1e17);
        }
        assertEq(hook.cumulativeAlpha(), 0);
        assertEq(hook.sharesOf(curator), 0);
    }

    // an attacker pushes the price right before the curator's rebalance to distort its settlement
    function test_sandwichedRebalanceReverts() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);
        _nextBlock();

        _swapToTick(-400);
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.PriceManipulated.selector);
        hook.rebalance(-120, 120);
    }

    // pricing a deposit at a pushed price would mint the attacker cheap shares
    function test_sandwichedDepositReverts() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);
        _nextBlock();

        _swapToTick(400);
        vm.prank(attacker);
        vm.expectRevert(AlphaLedgerHook.PriceManipulated.selector);
        hook.deposit(1e18, 1e18);
    }

    function test_sandwichedWithdrawReverts() public {
        vm.prank(victim);
        uint256 shares = hook.deposit(10e18, 10e18);
        _nextBlock();

        _swapToTick(-400);
        vm.prank(victim);
        vm.expectRevert(AlphaLedgerHook.PriceManipulated.selector);
        hook.withdraw(shares);
    }

    // normal trading inside the block is fine
    function test_smallSameBlockMoveAllowed() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);
        _nextBlock();

        _swapToTick(-120);
        vm.prank(curator);
        hook.rebalance(-240, 120);
        assertEq(hook.tickLower(), -240);
    }

    // a real market move is accepted once it has lasted past the block
    function test_actionsResumeInLaterBlock() public {
        vm.prank(victim);
        hook.deposit(10e18, 10e18);
        _nextBlock();

        _swapToTick(-400);
        _nextBlock();
        vm.prank(curator);
        hook.rebalance(-600, 0);
        assertEq(hook.tickLower(), -600);
    }

    function test_tokenCallbackCannotReenter() public {
        ReentrantToken evil = new ReentrantToken();
        MockERC20 other = new MockERC20("Other", "OTH", 18);
        (Currency c0, Currency c1) = address(evil) < address(other)
            ? (Currency.wrap(address(evil)), Currency.wrap(address(other)))
            : (Currency.wrap(address(other)), Currency.wrap(address(evil)));

        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ (0x7777 << 144)
        );
        deployCodeTo(
            "AlphaLedgerHook.sol:AlphaLedgerHook",
            abi.encode(
                manager,
                curator,
                int24(-600),
                int24(600),
                uint256(2000),
                uint256(1_000_000e18),
                address(0),
                false,
                int24(0)
            ),
            flags
        );
        AlphaLedgerHook target = AlphaLedgerHook(flags);
        manager.initialize(PoolKey(c0, c1, 3000, 60, IHooks(flags)), SQRT_PRICE_1_1);

        evil.mint(address(this), 100e18);
        other.mint(address(this), 100e18);
        evil.approve(flags, type(uint256).max);
        other.approve(flags, type(uint256).max);

        evil.arm(target);
        target.deposit(10e18, 10e18);
        assertEq(evil.caught(), AlphaLedgerHook.Reentrancy.selector);
    }

    function test_zeroCuratorRejected() public {
        vm.expectRevert(AlphaLedgerHook.ZeroAddress.selector);
        new AlphaLedgerHook(
            manager, address(0), -600, 600, 2000, 1e18, AlphaLedgerHook.OracleConfig(address(0), false, 0)
        );
    }

    function _fund(address who, uint256 amount) internal {
        MockERC20(Currency.unwrap(currency0)).mint(who, amount);
        MockERC20(Currency.unwrap(currency1)).mint(who, amount);
        vm.startPrank(who);
        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        vm.stopPrank();
    }
}
