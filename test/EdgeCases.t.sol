// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

contract EdgeCasesTest is AlphaLedgerFixture {
    function _unboundHook() internal returns (AlphaLedgerHook) {
        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ uint160(0x7171 << 144)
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
        return AlphaLedgerHook(flags);
    }

    // ---- before a pool is bound ----

    function test_depositBeforePoolBoundReverts() public {
        AlphaLedgerHook h = _unboundHook();
        vm.expectRevert(AlphaLedgerHook.PoolNotBound.selector);
        h.deposit(1e18, 1e18);
    }

    function test_rebalanceBeforePoolBoundReverts() public {
        AlphaLedgerHook h = _unboundHook();
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.PoolNotBound.selector);
        h.rebalance(-1200, 1200);
    }

    // ---- share accounting ----

    function test_dustFirstDepositReverts() public {
        vm.expectRevert(AlphaLedgerHook.ZeroShares.selector);
        hook.deposit(400, 400);
    }

    function test_emptyDepositReverts() public {
        hook.deposit(10e18, 10e18);
        _nextBlock();
        vm.expectRevert(AlphaLedgerHook.ZeroShares.selector);
        hook.deposit(0, 0);
    }

    function test_withdrawZeroReverts() public {
        hook.deposit(10e18, 10e18);
        vm.expectRevert(AlphaLedgerHook.InsufficientShares.selector);
        hook.withdraw(0);
    }

    function test_vaultReopensAfterFullExit() public {
        hook.deposit(10e18, 10e18);
        _goodDecision();
        _nextBlock();
        hook.withdraw(hook.sharesOf(address(this)));
        assertEq(hook.sharesOf(address(this)), 0);

        _nextBlock();
        vm.startPrank(alice);
        _fundAlice();
        uint256 shares = hook.deposit(5e18, 5e18);
        vm.stopPrank();
        assertGt(shares, 0);

        _nextBlock();
        vm.prank(alice);
        (uint256 a0, uint256 a1) = hook.withdraw(shares);
        // alice gets back what she put in, give or take the dust left by the earlier exit
        assertApproxEqRel(a0 + a1, 10e18, 0.01e18);
    }

    // call inside vm.startPrank(alice)
    function _fundAlice() internal {
        MockERC20 t0 = MockERC20(Currency.unwrap(currency0));
        MockERC20 t1 = MockERC20(Currency.unwrap(currency1));
        t0.mint(alice, 100e18);
        t1.mint(alice, 100e18);
        t0.approve(address(hook), type(uint256).max);
        t1.approve(address(hook), type(uint256).max);
    }

    function test_sharesTrackOwnershipAcrossLPs() public {
        hook.deposit(10e18, 10e18);
        _nextBlock();
        vm.startPrank(alice);
        _fundAlice();
        hook.deposit(10e18, 10e18);
        vm.stopPrank();
        // two equal deposits own (almost) equal halves; the first pays the dead shares
        assertApproxEqRel(hook.sharesOf(address(this)), hook.sharesOf(alice), 1e12);
        assertEq(hook.totalShares(), hook.sharesOf(address(this)) + hook.sharesOf(alice) + 1000);
    }

    // ---- curator inputs ----

    function test_rebalanceRejectsInvertedRange() public {
        hook.deposit(10e18, 10e18);
        vm.startPrank(curator);
        vm.expectRevert(AlphaLedgerHook.InvalidTicks.selector);
        hook.rebalance(600, -600);
        vm.expectRevert(AlphaLedgerHook.InvalidTicks.selector);
        hook.rebalance(600, 600);
        vm.stopPrank();
    }

    function test_rebalanceRejectsTicksOutOfBounds() public {
        hook.deposit(10e18, 10e18);
        int24 beyond = (TickMath.MAX_TICK / 60 + 1) * 60;
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.InvalidTicks.selector);
        hook.rebalance(-600, beyond);
    }

    function test_curatorCanParkLiquidityOutOfRange() public {
        hook.deposit(10e18, 10e18);
        vm.prank(curator);
        hook.rebalance(1200, 2400);
        assertEq(hook.tickLower(), 1200);
        assertGt(hook.liquidity(), 0);
    }

    // ---- reputation ----

    function test_capacityNeedsMinimumTrackRecord() public {
        hook.deposit(10e18, 10e18);
        _goodDecision();
        _oscillate(5, 0.2e18);
        vm.prank(curator);
        hook.rebalance(-120, 120);
        // two settled curator decisions: still not enough history to unlock capacity
        assertEq(hook.curatorDecisions(), 2);
        assertEq(hook.capacity(), hook.baseCapacity());
    }

    function test_losingRecordKeepsBaseCapacity() public {
        hook.deposit(10e18, 10e18);
        for (uint256 i; i < 2; i++) {
            _badDecision();
        }
        assertGe(hook.curatorDecisions(), 3);
        assertEq(hook.capacity(), hook.baseCapacity());
    }

    // ---- pool rules ----

    function test_externalRemoveLiquidityReverts() public {
        hook.deposit(10e18, 10e18);
        IPoolManager.ModifyLiquidityParams memory params =
            IPoolManager.ModifyLiquidityParams({tickLower: -600, tickUpper: 600, liquidityDelta: -1e18, salt: 0});
        vm.expectRevert();
        modifyLiquidityRouter.modifyLiquidity(key, params, ZERO_BYTES);
    }

    function test_unusedCallbacksRevert() public {
        IPoolManager.ModifyLiquidityParams memory params;
        BalanceDelta zero;
        vm.expectRevert(AlphaLedgerHook.HookNotImplemented.selector);
        hook.afterInitialize(address(0), key, 0, 0);
        vm.expectRevert(AlphaLedgerHook.HookNotImplemented.selector);
        hook.afterAddLiquidity(address(0), key, params, zero, zero, ZERO_BYTES);
        vm.expectRevert(AlphaLedgerHook.HookNotImplemented.selector);
        hook.afterRemoveLiquidity(address(0), key, params, zero, zero, ZERO_BYTES);
        vm.expectRevert(AlphaLedgerHook.HookNotImplemented.selector);
        hook.beforeDonate(address(0), key, 0, 0, ZERO_BYTES);
        vm.expectRevert(AlphaLedgerHook.HookNotImplemented.selector);
        hook.afterDonate(address(0), key, 0, 0, ZERO_BYTES);
    }

    function test_swapsStillRouteThroughTheVault() public {
        hook.deposit(10e18, 10e18);
        uint256 before = currency1.balanceOf(address(this));
        swap(key, true, -0.1e18, ZERO_BYTES);
        assertGt(currency1.balanceOf(address(this)), before, "trader received token1");
    }
}
