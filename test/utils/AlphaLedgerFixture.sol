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
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {AlphaMath} from "../../src/libraries/AlphaMath.sol";
import {AlphaLedgerHook} from "../../src/AlphaLedgerHook.sol";

abstract contract AlphaLedgerFixture is Test, Deployers {
    using StateLibrary for IPoolManager;

    AlphaLedgerHook hook;
    address curator = makeAddr("curator");
    address alice = makeAddr("alice");

    function setUp() public virtual {
        deployFreshManagerAndRouters();
        (currency0, currency1) = deployMintAndApprove2Currencies();

        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ (0x4444 << 144)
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

    // real markets move over many blocks; the vault's same-block guard needs time to pass in tests
    function _nextBlock() internal {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
    }

    function _lastAlpha() internal view returns (int256) {
        return hook.cumulativeAlpha();
    }

    // push the price to an exact tick (never past it, so an empty range can't send it to the limit)
    function _swapToTick(int24 tick) internal {
        uint160 target = TickMath.getSqrtPriceAtTick(tick);
        (uint160 current,,,) = manager.getSlot0(key.toId());
        bool zeroForOne = target < current;
        swapRouter.swap(
            key,
            IPoolManager.SwapParams({zeroForOne: zeroForOne, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    // everything the vault holds (position + idle), valued in token1 at the pool price
    function _vaultValue() internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(hook.tickLower()),
            TickMath.getSqrtPriceAtTick(hook.tickUpper()),
            hook.liquidity()
        );
        uint256 b0 = currency0.balanceOf(address(hook));
        uint256 b1 = currency1.balanceOf(address(hook));
        return AlphaMath.valueInToken1(a0 + b0, a1 + b1, sqrtPriceX96);
    }

    function _valueAtPool(uint256 amount0, uint256 amount1) internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        return AlphaMath.valueInToken1(amount0, amount1, sqrtPriceX96);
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
            abi.encode(manager, curator, int24(-600), int24(600), uint256(2000), cap, address(0), false, int24(0)),
            flags
        );
        h = AlphaLedgerHook(flags);
        manager.initialize(PoolKey(currency0, currency1, 3000, 60, IHooks(flags)), SQRT_PRICE_1_1);
    }
}
