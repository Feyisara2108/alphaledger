// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {AlphaMath} from "../src/libraries/AlphaMath.sol";

// external wrapper so library reverts can be tested
contract AlphaMathHarness {
    function amounts(uint160 p, uint160 lo, uint160 hi, uint128 l) external pure returns (uint256, uint256) {
        return AlphaMath.amountsForLiquidity(p, lo, hi, l);
    }

    function fee(uint160 a, uint160 b, uint160 lo, uint160 hi, uint128 l, uint24 f)
        external
        pure
        returns (uint256, uint256)
    {
        return AlphaMath.shadowFee(a, b, lo, hi, l, f);
    }
}

contract ShadowFeeTest is Test {
    uint128 constant L = 1e18;
    uint24 constant FEE = 3000;
    uint160 lower;
    uint160 upper;

    function setUp() public {
        lower = TickMath.getSqrtPriceAtTick(-600);
        upper = TickMath.getSqrtPriceAtTick(600);
    }

    function _p(int24 tick) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(tick);
    }

    function test_noOverlap_noFee() public view {
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(_p(1000), _p(2000), lower, upper, L, FEE);
        assertEq(f0 + f1, 0);
    }

    function test_noPriceMove_noFee() public view {
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(_p(10), _p(10), lower, upper, L, FEE);
        assertEq(f0 + f1, 0);
    }

    function test_priceDown_paysToken0() public view {
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(_p(300), _p(-300), lower, upper, L, FEE);
        uint256 in0 = SqrtPriceMath.getAmount0Delta(_p(-300), _p(300), L, false);
        assertEq(f1, 0);
        assertEq(f0, in0 * FEE / (1e6 - FEE));
    }

    function test_priceUp_paysToken1() public view {
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(_p(-300), _p(300), lower, upper, L, FEE);
        uint256 in1 = SqrtPriceMath.getAmount1Delta(_p(-300), _p(300), L, false);
        assertEq(f0, 0);
        assertEq(f1, in1 * FEE / (1e6 - FEE));
    }

    function test_swapLeavingRange_isClipped() public view {
        (, uint256 crossing) = AlphaMath.shadowFee(_p(0), _p(5000), lower, upper, L, FEE);
        (, uint256 toEdge) = AlphaMath.shadowFee(_p(0), _p(600), lower, upper, L, FEE);
        assertEq(crossing, toEdge);
    }

    function testFuzz_splitSwapAddsUp(int24 a, int24 b, int24 c) public view {
        a = int24(bound(a, -1000, 1000));
        b = int24(bound(b, -1000, 1000));
        c = int24(bound(c, -1000, 1000));
        // sort so a <= b <= c and the path is one-directional
        if (a > b) (a, b) = (b, a);
        if (b > c) (b, c) = (c, b);
        if (a > b) (a, b) = (b, a);

        (, uint256 whole) = AlphaMath.shadowFee(_p(a), _p(c), lower, upper, L, FEE);
        (, uint256 first) = AlphaMath.shadowFee(_p(a), _p(b), lower, upper, L, FEE);
        (, uint256 second) = AlphaMath.shadowFee(_p(b), _p(c), lower, upper, L, FEE);
        assertApproxEqAbs(whole, first + second, 2);
    }

    function testFuzz_neverMoreThanFullTraversal(int24 from, int24 to) public view {
        from = int24(bound(from, TickMath.MIN_TICK, TickMath.MAX_TICK));
        to = int24(bound(to, TickMath.MIN_TICK, TickMath.MAX_TICK));
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(_p(from), _p(to), lower, upper, L, FEE);
        (uint256 max0,) = AlphaMath.shadowFee(upper, lower, lower, upper, L, FEE);
        (, uint256 max1) = AlphaMath.shadowFee(lower, upper, lower, upper, L, FEE);
        assertLe(f0, max0);
        assertLe(f1, max1);
    }
}

contract AlphaMathTest is Test {
    uint128 constant L = 1e18;
    uint160 lower;
    uint160 upper;
    AlphaMathHarness harness;

    function setUp() public {
        lower = TickMath.getSqrtPriceAtTick(-600);
        upper = TickMath.getSqrtPriceAtTick(600);
        harness = new AlphaMathHarness();
    }

    function test_belowRange_isAllToken0() public view {
        uint160 price = TickMath.getSqrtPriceAtTick(-1200);
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);
        assertEq(a1, 0, "no token1 below range");
        assertEq(a0, SqrtPriceMath.getAmount0Delta(lower, upper, L, false));
    }

    function test_aboveRange_isAllToken1() public view {
        uint160 price = TickMath.getSqrtPriceAtTick(1200);
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);
        assertEq(a0, 0, "no token0 above range");
        assertEq(a1, SqrtPriceMath.getAmount1Delta(lower, upper, L, false));
    }

    function test_inRange_holdsBothTokens() public view {
        uint160 price = TickMath.getSqrtPriceAtTick(100);
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);
        assertGt(a0, 0);
        assertGt(a1, 0);
    }

    function test_symmetricRangeAtPriceOne_isBalanced() public view {
        uint160 price = TickMath.getSqrtPriceAtTick(0);
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);
        assertApproxEqRel(a0, a1, 1e12, "balanced within 0.0001%");
    }

    function test_revertsOnInvalidRange() public {
        vm.expectRevert(AlphaMath.InvalidRange.selector);
        harness.amounts(lower, upper, lower, L);
    }

    function test_valueAtPriceOne_isSimpleSum() public pure {
        uint160 one = uint160(FixedPoint96.Q96);
        assertEq(AlphaMath.valueInToken1(5e18, 7e18, one), 12e18);
    }

    function test_valueAtPriceFour() public pure {
        // sqrtPrice 2 -> price 4
        uint160 two = uint160(2 * FixedPoint96.Q96);
        assertEq(AlphaMath.valueInToken1(3e18, 1e18, two), 13e18);
    }

    function testFuzz_amountsBoundedByRangeExtremes(int24 tick) public view {
        tick = int24(bound(tick, TickMath.MIN_TICK, TickMath.MAX_TICK));
        uint160 price = TickMath.getSqrtPriceAtTick(tick);

        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);

        assertLe(a0, SqrtPriceMath.getAmount0Delta(lower, upper, L, false));
        assertLe(a1, SqrtPriceMath.getAmount1Delta(lower, upper, L, false));
    }

    function testFuzz_compositionMonotonicInPrice(int24 tickA, int24 tickB) public view {
        tickA = int24(bound(tickA, -2000, 2000));
        tickB = int24(bound(tickB, -2000, 2000));
        if (tickA > tickB) (tickA, tickB) = (tickB, tickA);

        (uint256 a0Low, uint256 a1Low) =
            AlphaMath.amountsForLiquidity(TickMath.getSqrtPriceAtTick(tickA), lower, upper, L);
        (uint256 a0High, uint256 a1High) =
            AlphaMath.amountsForLiquidity(TickMath.getSqrtPriceAtTick(tickB), lower, upper, L);

        assertGe(a0Low, a0High, "token0 decreases as price rises");
        assertLe(a1Low, a1High, "token1 increases as price rises");
    }

    function test_shadowFeeRejectsBadInputs() public {
        uint160 lo = TickMath.getSqrtPriceAtTick(-600);
        uint160 hi = TickMath.getSqrtPriceAtTick(600);
        vm.expectRevert(AlphaMath.InvalidRange.selector);
        harness.fee(lo, hi, hi, lo, 1e18, 3000);
        vm.expectRevert(AlphaMath.InvalidFee.selector);
        harness.fee(lo, hi, lo, hi, 1e18, 1_000_000);
    }
}
