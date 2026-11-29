// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";

contract AlphaLedgerHookTest is Test, Deployers {
    using StateLibrary for IPoolManager;

    AlphaLedgerHook hook;
    address curator = makeAddr("curator");
    address alice = makeAddr("alice");

    function setUp() public {
        deployFreshManagerAndRouters();
        (currency0, currency1) = deployMintAndApprove2Currencies();

        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ (0x4444 << 144)
        );
        deployCodeTo("AlphaLedgerHook.sol:AlphaLedgerHook", abi.encode(manager, curator, int24(-600), int24(600), uint256(2000), uint256(1_000_000e18)), flags);
        hook = AlphaLedgerHook(flags);

        key = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        manager.initialize(key, SQRT_PRICE_1_1);

        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
    }

    function _oscillate(uint256 rounds, int256 amount) internal {
        for (uint256 i; i < rounds; i++) {
            swap(key, true, -amount, ZERO_BYTES);
            swap(key, false, -amount, ZERO_BYTES);
        }
    }

    function _lastAlpha() internal view returns (int256) {
        return hook.cumulativeAlpha();
    }

    function test_bindsPool() public view {
        assertTrue(hook.poolBound());
        (Currency c0,,,,) = hook.poolKey();
        assertEq(Currency.unwrap(c0), Currency.unwrap(currency0));
    }

    function test_secondPoolReverts() public {
        PoolKey memory other = PoolKey(currency0, currency1, 500, 10, IHooks(address(hook)));
        vm.expectRevert();
        manager.initialize(other, SQRT_PRICE_1_1);
    }

    function test_externalLiquidityReverts() public {
        vm.expectRevert();
        modifyLiquidityRouter.modifyLiquidity(key, LIQUIDITY_PARAMS, ZERO_BYTES);
    }

    function test_depositAddsLiquidityAndMintsShares() public {
        uint256 shares = hook.deposit(10e18, 10e18);
        assertGt(shares, 0);
        assertEq(hook.sharesOf(address(this)), shares);
        assertGt(hook.liquidity(), 0);
        assertEq(manager.getLiquidity(key.toId()), hook.liquidity());
        assertTrue(hook.decisionOpen());
    }

    function test_withdrawReturnsFunds() public {
        uint256 shares = hook.deposit(10e18, 10e18);
        uint256 bal0 = currency0.balanceOfSelf();
        uint256 bal1 = currency1.balanceOfSelf();

        hook.withdraw(shares);

        assertApproxEqRel(currency0.balanceOfSelf() - bal0, 10e18, 1e15);
        assertApproxEqRel(currency1.balanceOfSelf() - bal1, 10e18, 1e15);
        assertEq(hook.sharesOf(address(this)), 0);
    }

    function test_onlyCuratorCanRebalance() public {
        hook.deposit(10e18, 10e18);
        vm.expectRevert(AlphaLedgerHook.NotCurator.selector);
        hook.rebalance(-120, 120);
    }

    function test_rebalanceRejectsUnalignedTicks() public {
        hook.deposit(10e18, 10e18);
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.InvalidTicks.selector);
        hook.rebalance(-100, 100);
    }

    // keeping the same range: shadow equals the real position, so alpha is ~0
    function test_holdDecisionHasNearZeroAlpha() public {
        hook.deposit(10e18, 10e18);
        _oscillate(5, 0.5e18);

        // the next deposit settles the hold decision
        hook.deposit(1e18, 1e18);

        int256 alpha = _lastAlpha();
        assertLt(alpha < 0 ? -alpha : alpha, 1e12, "hold alpha should be dust");
    }

    // concentrating around active trading earns more fees than the old wide range would have
    function test_goodDecisionHasPositiveAlpha() public {
        hook.deposit(10e18, 10e18);
        _goodDecision();
        assertGt(_lastAlpha(), 0, "concentrating should beat the wide range");
    }

    // widening away from active trading earns less than the old range would have
    function test_badDecisionHasNegativeAlpha() public {
        hook.deposit(10e18, 10e18);
        _badDecision();
        assertLt(_lastAlpha(), 0, "widening should lose to the old range");
    }

    function test_sameRangeRebalanceReverts() public {
        hook.deposit(10e18, 10e18);
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.SameRange.selector);
        hook.rebalance(-600, 600);
    }

    // ---- performance fee ----

    function test_curatorPaidOnPositiveAlpha() public {
        hook.deposit(10e18, 10e18);
        _goodDecision();
        assertGt(hook.sharesOf(curator), 0, "curator earns fee shares");
        assertEq(hook.highWaterMark(), hook.cumulativeAlpha());
    }

    function test_curatorNotPaidOnNegativeAlpha() public {
        hook.deposit(10e18, 10e18);
        _badDecision();
        assertEq(hook.sharesOf(curator), 0, "no fee for losing decisions");
        assertEq(hook.highWaterMark(), 0);
    }

    // after a loss, the curator must earn it back before any new fee
    function test_highWaterMarkBlocksFeeUntilRecovered() public {
        hook.deposit(10e18, 10e18);
        _badDecision();
        int256 afterLoss = hook.cumulativeAlpha();
        assertLt(afterLoss, 0);

        _goodDecision();
        assertGt(hook.cumulativeAlpha(), afterLoss, "recovered part of the loss");
        assertLt(hook.cumulativeAlpha(), 0, "but not all of it");
        assertEq(hook.sharesOf(curator), 0, "still below the high-water mark");
    }

    function test_feeDilutesButNeverDrainsLPs() public {
        hook.deposit(10e18, 10e18);
        _goodDecision();
        uint256 lpShares = hook.sharesOf(address(this));
        (uint256 out0, uint256 out1) = hook.withdraw(lpShares);
        assertGt(out0 + out1, 19e18, "LP keeps almost everything");
    }

    function test_feeCapEnforced() public {
        vm.expectRevert();
        new AlphaLedgerHook(manager, curator, -600, 600, 3001, 1e18);
    }

    // ---- reputation / capacity ----

    function test_capacityStartsAtBase() public view {
        assertEq(hook.capacity(), hook.baseCapacity());
    }

    function test_depositAboveCapacityReverts() public {
        AlphaLedgerHook small = _deployHook(0x6666, 15e18);
        MockERC20(Currency.unwrap(currency0)).approve(address(small), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(small), type(uint256).max);
        vm.expectRevert(AlphaLedgerHook.CapacityExceeded.selector);
        small.deposit(10e18, 10e18);
    }

    function test_provenCuratorUnlocksMoreCapacity() public {
        hook.deposit(10e18, 10e18);
        uint256 base = hook.capacity();
        for (uint256 i; i < 3; i++) {
            _goodDecision();
        }
        // the last rebalance opens a decision that is not settled yet
        assertEq(hook.curatorDecisions(), 5);
        assertEq(hook.winningDecisions(), 3);
        assertGt(hook.cumulativeAlpha(), 0);
        assertEq(hook.capacity(), base * 2, "60% win rate doubles capacity");
    }

    // ---- helpers ----

    function _goodDecision() internal {
        vm.prank(curator);
        hook.rebalance(-120, 120);
        _oscillate(5, 0.2e18);
        vm.prank(curator);
        hook.rebalance(-600, 600);
    }

    function _badDecision() internal {
        vm.prank(curator);
        hook.rebalance(-6000, 6000);
        _oscillate(5, 0.2e18);
        vm.prank(curator);
        hook.rebalance(-600, 600);
    }

    function _deployHook(uint256 salt, uint256 cap) internal returns (AlphaLedgerHook h) {
        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ uint160(salt << 144)
        );
        deployCodeTo(
            "AlphaLedgerHook.sol:AlphaLedgerHook",
            abi.encode(manager, curator, int24(-600), int24(600), uint256(2000), cap),
            flags
        );
        h = AlphaLedgerHook(flags);
        manager.initialize(PoolKey(currency0, currency1, 3000, 60, IHooks(flags)), SQRT_PRICE_1_1);
    }

    function test_dynamicFeePoolRejected() public {
        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ (0x5555 << 144)
        );
        deployCodeTo("AlphaLedgerHook.sol:AlphaLedgerHook", abi.encode(manager, curator, int24(-600), int24(600), uint256(2000), uint256(1_000_000e18)), flags);
        PoolKey memory dyn = PoolKey(currency0, currency1, LPFeeLibrary.DYNAMIC_FEE_FLAG, 60, IHooks(flags));
        vm.expectRevert();
        manager.initialize(dyn, SQRT_PRICE_1_1);
    }
}
