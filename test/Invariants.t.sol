// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

// random LPs, traders and curator moves in any order
contract Handler is Test {
    using StateLibrary for IPoolManager;

    AlphaLedgerHook hook;
    IPoolManager manager;
    PoolSwapTest router;
    PoolKey key;
    address curator;
    address[3] public lps;

    constructor(
        AlphaLedgerHook _hook,
        IPoolManager _manager,
        PoolSwapTest _router,
        PoolKey memory _key,
        address _curator
    ) {
        hook = _hook;
        manager = _manager;
        router = _router;
        key = _key;
        curator = _curator;
        lps = [makeAddr("lp0"), makeAddr("lp1"), makeAddr("lp2")];

        MockERC20 t0 = MockERC20(Currency.unwrap(key.currency0));
        MockERC20 t1 = MockERC20(Currency.unwrap(key.currency1));
        t0.mint(address(this), 1e30);
        t1.mint(address(this), 1e30);
        t0.approve(address(router), type(uint256).max);
        t1.approve(address(router), type(uint256).max);
        for (uint256 i; i < 3; i++) {
            t0.mint(lps[i], 1e24);
            t1.mint(lps[i], 1e24);
            vm.startPrank(lps[i]);
            t0.approve(address(hook), type(uint256).max);
            t1.approve(address(hook), type(uint256).max);
            vm.stopPrank();
        }
    }

    function deposit(uint256 who, uint256 a0, uint256 a1) external {
        a0 = bound(a0, 0, 50e18);
        a1 = bound(a1, 0, 50e18);
        vm.prank(lps[who % 3]);
        try hook.deposit(a0, a1) {} catch {}
    }

    function withdraw(uint256 who, uint256 fraction) external {
        address lp = lps[who % 3];
        uint256 shares = hook.sharesOf(lp) * bound(fraction, 1, 100) / 100;
        if (shares == 0) return;
        vm.prank(lp);
        try hook.withdraw(shares) {} catch {}
    }

    function swapTo(int24 offset) external {
        if (hook.totalShares() == 0) return;
        (uint160 current, int24 tick,,) = manager.getSlot0(key.toId());
        int24 target = tick + int24(bound(offset, -900, 900));
        uint160 limit = TickMath.getSqrtPriceAtTick(target);
        if (limit == current) return;
        router.swap(
            key,
            IPoolManager.SwapParams({zeroForOne: limit < current, amountSpecified: -1e24, sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function rebalance(int24 lowerOffset, int24 width) external {
        (, int24 tick,,) = manager.getSlot0(key.toId());
        int24 lower = (tick / 60 + int24(bound(lowerOffset, -50, 10))) * 60;
        int24 upper = lower + int24(bound(width, 1, 100)) * 60;
        vm.prank(curator);
        try hook.rebalance(lower, upper) {} catch {}
    }

    function nextBlock() external {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
    }
}

contract InvariantsTest is AlphaLedgerFixture {
    using StateLibrary for IPoolManager;

    Handler handler;

    function setUp() public override {
        super.setUp();
        handler = new Handler(hook, manager, swapRouter, key, curator);
        targetContract(address(handler));
    }

    function invariant_sharesAddUp() public view {
        uint256 sum = 1000 + hook.sharesOf(curator);
        for (uint256 i; i < 3; i++) {
            sum += hook.sharesOf(handler.lps(i));
        }
        if (hook.totalShares() == 0) sum = 0;
        assertEq(hook.totalShares(), sum);
    }

    // nobody but the vault can hold liquidity in the pool
    function invariant_onlyVaultLiquidity() public view {
        (, int24 tick,,) = manager.getSlot0(key.toId());
        bool inRange = tick >= hook.tickLower() && tick < hook.tickUpper();
        assertEq(manager.getLiquidity(key.toId()), inRange ? hook.liquidity() : 0);
    }

    function invariant_highWaterMarkNonNegative() public view {
        assertGe(hook.highWaterMark(), 0);
    }

    function invariant_reputationConsistent() public view {
        assertLe(hook.winningDecisions(), hook.curatorDecisions());
        uint256 cap = hook.capacity();
        uint256 base = hook.baseCapacity();
        assertTrue(cap == base || cap == base * 2 || cap == base * 4);
        if (hook.cumulativeAlpha() <= 0 || hook.valueAdded() <= 0) assertEq(cap, base);
    }

    // no decision, no pay
    function invariant_curatorPaidOnlyAfterDecisions() public view {
        if (hook.sharesOf(curator) > 0) assertGt(hook.curatorDecisions(), 0);
    }
}
