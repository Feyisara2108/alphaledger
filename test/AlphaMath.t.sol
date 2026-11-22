// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {AlphaMath} from "../src/libraries/AlphaMath.sol";

/// @dev Wrapper so we can test library reverts via an external call.
contract AlphaMathHarness {
    function amounts(uint160 p, uint160 lo, uint160 hi, uint128 l) external pure returns (uint256, uint256) {
        return AlphaMath.amountsForLiquidity(p, lo, hi, l);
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

    // ---------------------------------------------------------------
    // amountsForLiquidity
    // ---------------------------------------------------------------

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

    /// Symmetric range around price 1.0 holds equal amounts of both tokens.
    function test_symmetricRangeAtPriceOne_isBalanced() public view {
        uint160 price = TickMath.getSqrtPriceAtTick(0);
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);
        assertApproxEqRel(a0, a1, 1e12, "balanced within 0.0001%");
    }

    function test_revertsOnInvalidRange() public {
        vm.expectRevert(AlphaMath.InvalidRange.selector);
        harness.amounts(lower, upper, lower, L);
    }

    // ---------------------------------------------------------------
    // valueInToken1
    // ---------------------------------------------------------------

    function test_valueAtPriceOne_isSimpleSum() public pure {
        uint160 one = uint160(FixedPoint96.Q96);
        assertEq(AlphaMath.valueInToken1(5e18, 7e18, one), 12e18);
    }

    function test_valueAtPriceFour() public pure {
        // sqrtPrice = 2  =>  price = 4  =>  1 token0 = 4 token1
        uint160 two = uint160(2 * FixedPoint96.Q96);
        assertEq(AlphaMath.valueInToken1(3e18, 1e18, two), 13e18);
    }

    // ---------------------------------------------------------------
    // Fuzz: properties that must hold at any price
    // ---------------------------------------------------------------

    /// A position can never hold more token0 than when fully below range,
    /// nor more token1 than when fully above range.
    function testFuzz_amountsBoundedByRangeExtremes(int24 tick) public view {
        tick = int24(bound(tick, TickMath.MIN_TICK, TickMath.MAX_TICK));
        uint160 price = TickMath.getSqrtPriceAtTick(tick);

        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(price, lower, upper, L);

        assertLe(a0, SqrtPriceMath.getAmount0Delta(lower, upper, L, false));
        assertLe(a1, SqrtPriceMath.getAmount1Delta(lower, upper, L, false));
    }

    /// As price rises, the position sells token0 and accumulates token1.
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
}
