// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {AlphaMath} from "../src/libraries/AlphaMath.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

// Compares AlphaLedger with the two benchmarks other curator-scoring designs use:
// holding the deposit (HODL) and a passive full-range position funded with the deposit.
contract BenchmarksTest is AlphaLedgerFixture {
    using StateLibrary for IPoolManager;

    uint256 constant DEPOSIT = 10e18;

    // passive full-range twin, marked along the same price path
    uint128 twinLiquidity;
    uint256 twinIdle0;
    uint256 twinIdle1;
    uint256 twinFee0;
    uint256 twinFee1;

    function setUp() public override {
        super.setUp();
        hook.deposit(DEPOSIT, DEPOSIT);
        _openTwin();
        _nextBlock();
    }

    // A curator widens the range away from where trading happens. It costs the vault fees,
    // but the vault is still more concentrated than full range, so both benchmarks call it a win.
    function test_benchmarksRewardAHarmfulDecision() public {
        vm.prank(curator);
        hook.rebalance(-1800, 1800);
        _sideways(10, 300);

        _nextBlock();
        vm.prank(curator);
        hook.rebalance(-600, 600);
        int256 alpha = hook.lastAlpha();

        // measured after settlement, once the position's fees are collected
        int256 hodlScore = int256(_vaultValue()) - int256(_valueAtPool(DEPOSIT, DEPOSIT));
        int256 twinScore = int256(_vaultValue()) - int256(_twinValue());

        console2.log("vs HODL           ", hodlScore);
        console2.log("vs full-range twin", twinScore);
        console2.log("AlphaLedger alpha ", alpha);

        assertGt(hodlScore, 0, "HODL benchmark: curator added value");
        assertGt(twinScore, 0, "full-range benchmark: curator added value");
        assertLt(alpha, 0, "AlphaLedger: the decision lost money vs not making it");
        assertEq(hook.sharesOf(curator), 0, "so the curator is not paid");
    }

    // A curator who never acts beats both benchmarks in a quiet market and would be paid every epoch.
    function test_benchmarksPayACuratorWhoDoesNothing() public {
        _sideways(10, 300);

        // an LP withdrawal settles the window and collects fees
        _nextBlock();
        hook.withdraw(1);

        int256 hodlScore = int256(_vaultValue()) - int256(_valueAtPool(DEPOSIT, DEPOSIT));
        int256 twinScore = int256(_vaultValue()) - int256(_twinValue());

        console2.log("vs HODL           ", hodlScore);
        console2.log("vs full-range twin", twinScore);
        console2.log("AlphaLedger credit", hook.cumulativeAlpha());

        assertGt(hodlScore, 0);
        assertGt(twinScore, 0);
        assertEq(hook.curatorDecisions(), 0, "no decision made");
        assertEq(hook.cumulativeAlpha(), 0, "no credit");
        assertEq(hook.sharesOf(curator), 0, "no fee");
    }

    // One epoch, two decisions: a benchmark gives one number, AlphaLedger shows which decision helped.
    function test_attributionSeparatesGoodAndBadDecisions() public {
        vm.prank(curator);
        hook.rebalance(-180, 180);
        _sideways(6, 120);

        _nextBlock();
        vm.prank(curator);
        hook.rebalance(-4200, 4200);
        int256 good = hook.lastAlpha();
        _sideways(6, 120);

        _nextBlock();
        vm.prank(curator);
        hook.rebalance(-600, 600);
        int256 bad = hook.lastAlpha();
        int256 epochVsTwin = int256(_vaultValue()) - int256(_twinValue());

        console2.log("epoch vs full-range twin", epochVsTwin);
        console2.log("decision 1 (concentrate)", good);
        console2.log("decision 2 (widen)      ", bad);

        assertGt(good, 0, "decision 1 added value");
        assertLt(bad, 0, "decision 2 destroyed value");
        assertEq(hook.curatorDecisions(), 2);
        assertEq(hook.winningDecisions(), 1);
        assertEq(hook.cumulativeAlpha(), good + bad, "net alpha is the sum of the decisions");
        assertGt(epochVsTwin, 0, "the benchmark calls the epoch a success");
        assertLt(hook.cumulativeAlpha(), 0, "but the curator's decisions lost value overall");
        assertApproxEqAbs(
            hook.highWaterMark(), good, 10, "paid once for decision 1, nothing more until the loss is recovered"
        );
    }

    // ---- helpers ----

    // price oscillates between -width and +width ticks, ending where it started
    function _sideways(uint256 rounds, int24 width) internal {
        for (uint256 i; i < rounds; i++) {
            _move(width);
            _move(-width);
        }
        _move(0);
    }

    function _move(int24 tick) internal {
        (uint160 before,,,) = manager.getSlot0(key.toId());
        _swapToTick(tick);
        (uint160 sqrtAfter,,,) = manager.getSlot0(key.toId());
        (uint256 f0, uint256 f1) =
            AlphaMath.shadowFee(before, sqrtAfter, _sqrtMin(), _sqrtMax(), twinLiquidity, key.fee);
        twinFee0 += f0;
        twinFee1 += f1;
    }

    function _openTwin() internal {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        twinLiquidity = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, _sqrtMin(), _sqrtMax(), DEPOSIT, DEPOSIT);
        (uint256 used0, uint256 used1) =
            AlphaMath.amountsForLiquidity(sqrtPriceX96, _sqrtMin(), _sqrtMax(), twinLiquidity);
        twinIdle0 = DEPOSIT - used0;
        twinIdle1 = DEPOSIT - used1;
    }

    function _twinValue() internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(sqrtPriceX96, _sqrtMin(), _sqrtMax(), twinLiquidity);
        return AlphaMath.valueInToken1(a0 + twinIdle0 + twinFee0, a1 + twinIdle1 + twinFee1, sqrtPriceX96);
    }

    function _sqrtMin() internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(60));
    }

    function _sqrtMax() internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(60));
    }
}
