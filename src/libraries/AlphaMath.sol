// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";

library AlphaMath {
    error InvalidRange();
    error InvalidFee();

    uint256 internal constant PIPS = 1_000_000;

    // token amounts held by a position at the given price (rounded down)
    function amountsForLiquidity(
        uint160 sqrtPriceX96,
        uint160 sqrtLowerX96,
        uint160 sqrtUpperX96,
        uint128 liquidity
    ) internal pure returns (uint256 amount0, uint256 amount1) {
        if (sqrtLowerX96 >= sqrtUpperX96) revert InvalidRange();

        if (sqrtPriceX96 <= sqrtLowerX96) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLowerX96, sqrtUpperX96, liquidity, false);
        } else if (sqrtPriceX96 >= sqrtUpperX96) {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLowerX96, sqrtUpperX96, liquidity, false);
        } else {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpperX96, liquidity, false);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLowerX96, sqrtPriceX96, liquidity, false);
        }
    }

    // value in token1 units: amount0 * price + amount1
    function valueInToken1(uint256 amount0, uint256 amount1, uint160 sqrtPriceX96)
        internal
        pure
        returns (uint256 value)
    {
        uint256 partial0 = FullMath.mulDiv(amount0, sqrtPriceX96, FixedPoint96.Q96);
        value = amount1 + FullMath.mulDiv(partial0, sqrtPriceX96, FixedPoint96.Q96);
    }

    // fee a position would have earned from a swap moving the price from sqrtFrom to sqrtTo
    function shadowFee(
        uint160 sqrtFromX96,
        uint160 sqrtToX96,
        uint160 sqrtLowerX96,
        uint160 sqrtUpperX96,
        uint128 liquidity,
        uint24 feePips
    ) internal pure returns (uint256 fee0, uint256 fee1) {
        if (sqrtLowerX96 >= sqrtUpperX96) revert InvalidRange();
        if (feePips >= PIPS) revert InvalidFee();
        if (sqrtFromX96 == sqrtToX96 || liquidity == 0 || feePips == 0) return (0, 0);

        bool zeroForOne = sqrtToX96 < sqrtFromX96;
        uint160 lo = zeroForOne ? sqrtToX96 : sqrtFromX96;
        uint160 hi = zeroForOne ? sqrtFromX96 : sqrtToX96;
        if (lo < sqrtLowerX96) lo = sqrtLowerX96;
        if (hi > sqrtUpperX96) hi = sqrtUpperX96;
        if (lo >= hi) return (0, 0);

        // fee is charged on top of the amount the curve consumes: in * f / (1 - f)
        if (zeroForOne) {
            uint256 in0 = SqrtPriceMath.getAmount0Delta(lo, hi, liquidity, false);
            fee0 = FullMath.mulDiv(in0, feePips, PIPS - feePips);
        } else {
            uint256 in1 = SqrtPriceMath.getAmount1Delta(lo, hi, liquidity, false);
            fee1 = FullMath.mulDiv(in1, feePips, PIPS - feePips);
        }
    }

    // composition from the pool price, valued at a separate (settlement) price
    function positionValue(
        uint160 sqrtPriceX96,
        uint160 sqrtLowerX96,
        uint160 sqrtUpperX96,
        uint128 liquidity,
        uint160 sqrtValuationX96
    ) internal pure returns (uint256) {
        (uint256 amount0, uint256 amount1) =
            amountsForLiquidity(sqrtPriceX96, sqrtLowerX96, sqrtUpperX96, liquidity);
        return valueInToken1(amount0, amount1, sqrtValuationX96);
    }
}
