// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";

/// @title AlphaMath
/// @notice Pure math used by AlphaLedger to measure positions: how many tokens a
///         concentrated liquidity position holds at a given price, and what that is worth.
/// @dev The same functions are used for the real vault position and for the shadow
///      (counterfactual) position, so both sides of a decision are measured identically.
library AlphaMath {
    error InvalidRange();

    /// @notice Token amounts held by a position of `liquidity` in [sqrtLowerX96, sqrtUpperX96]
    ///         when the pool is at `sqrtPriceX96`.
    /// @dev Rounds down, i.e. never overstates what the position holds.
    function amountsForLiquidity(
        uint160 sqrtPriceX96,
        uint160 sqrtLowerX96,
        uint160 sqrtUpperX96,
        uint128 liquidity
    ) internal pure returns (uint256 amount0, uint256 amount1) {
        if (sqrtLowerX96 >= sqrtUpperX96) revert InvalidRange();

        if (sqrtPriceX96 <= sqrtLowerX96) {
            // Price below range: position is entirely token0.
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLowerX96, sqrtUpperX96, liquidity, false);
        } else if (sqrtPriceX96 >= sqrtUpperX96) {
            // Price above range: position is entirely token1.
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLowerX96, sqrtUpperX96, liquidity, false);
        } else {
            // Price inside range: position holds both tokens.
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpperX96, liquidity, false);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLowerX96, sqrtPriceX96, liquidity, false);
        }
    }

    /// @notice Value of (amount0, amount1) expressed in token1 units at `sqrtPriceX96`.
    /// @dev price = (sqrtPriceX96 / 2^96)^2, so value = amount0 * price + amount1.
    ///      Computed as two mulDivs to avoid overflow across the full tick range.
    function valueInToken1(uint256 amount0, uint256 amount1, uint160 sqrtPriceX96)
        internal
        pure
        returns (uint256 value)
    {
        uint256 partial0 = FullMath.mulDiv(amount0, sqrtPriceX96, FixedPoint96.Q96);
        value = amount1 + FullMath.mulDiv(partial0, sqrtPriceX96, FixedPoint96.Q96);
    }

    /// @notice Convenience: value of a position (in token1 units) at a valuation price.
    /// @param sqrtPriceX96 Pool price that determines the token composition.
    /// @param sqrtValuationX96 Price used to value the tokens (e.g. an oracle/settlement price).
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
