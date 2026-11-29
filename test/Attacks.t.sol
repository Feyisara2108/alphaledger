// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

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

    function _fund(address who, uint256 amount) internal {
        MockERC20(Currency.unwrap(currency0)).mint(who, amount);
        MockERC20(Currency.unwrap(currency1)).mint(who, amount);
        vm.startPrank(who);
        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        vm.stopPrank();
    }
}
