// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";

library AlphaMath {
    error InvalidRange();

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
