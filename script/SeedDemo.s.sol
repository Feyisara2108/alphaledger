// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";

// Replays a demo story on a local deployment: two LPs, trading, and a mix of good and bad curator decisions.
contract SeedDemoScript is Script {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant ANVIL_KEY_1 = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    uint256 constant ANVIL_KEY_2 = 0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a;

    // anvil test keys locally; on a testnet the keys come from .env
    uint256 lpKey;
    uint256 curatorKey;
    uint256 lp2Key;

    AlphaLedgerHook hook;
    PoolSwapTest router;
    IPoolManager manager;
    PoolKey key;
    MockERC20 weth;
    MockERC20 usdc;
    int24 center;
    // +1 when WETH is token0 (tick up = ETH up), -1 otherwise
    int24 ethUp;
    bool wethIsToken0;

    function run() external {
        _load();

        // LPs join
        vm.startBroadcast(lpKey);
        _deposit(60_000e18, 20e18);
        vm.stopBroadcast();

        if (lp2Key != 0) {
            address lp2 = vm.addr(lp2Key);
            vm.startBroadcast(lp2Key);
            weth.mint(lp2, 100e18);
            usdc.mint(lp2, 300_000e18);
            weth.approve(address(hook), type(uint256).max);
            usdc.approve(address(hook), type(uint256).max);
            _deposit(30_000e18, 10e18);
            vm.stopBroadcast();
        }

        // 1: concentrate around active trading (good)
        _decide(center - 360, center + 360);
        _trade(center, 6);

        // 2: shift the range ahead of an ETH drop (good)
        _decide(_ethTick(-1500), _ethTick(300));
        _trend(-1000, 5);

        // 3: widen far away from where trading happens (bad)
        _decide(_current() - 6000, _current() + 6000);
        _trade(_current(), 6);

        // 4: re-concentrate around the new price (good)
        _decide(_current() - 300, _current() + 300);
        _trade(_current(), 6);

        // 5: left open so the dashboard shows a live decision
        _decide(_current() - 600, _current() + 600);
        _trade(_current(), 3);

        console2.log("decisions settled:", hook.curatorDecisions());
        console2.log("winning decisions:", hook.winningDecisions());
        console2.log("cumulative alpha:", hook.cumulativeAlpha());
        console2.log("curator fee shares:", hook.sharesOf(vm.addr(curatorKey)));
    }

    function _load() internal {
        bool local = block.chainid == 31337;
        lpKey = local ? ANVIL_KEY_0 : vm.envUint("PRIVATE_KEY");
        curatorKey = local ? ANVIL_KEY_1 : vm.envOr("CURATOR_PRIVATE_KEY", lpKey);
        lp2Key = local ? ANVIL_KEY_2 : vm.envOr("LP2_PRIVATE_KEY", uint256(0));

        string memory path = string.concat("./deployments/", vm.toString(block.chainid), ".json");
        string memory json = vm.readFile(path);
        hook = AlphaLedgerHook(vm.parseJsonAddress(json, ".hook"));
        router = PoolSwapTest(vm.parseJsonAddress(json, ".swapRouter"));
        manager = IPoolManager(vm.parseJsonAddress(json, ".poolManager"));
        weth = MockERC20(vm.parseJsonAddress(json, ".weth"));
        usdc = MockERC20(vm.parseJsonAddress(json, ".usdc"));
        wethIsToken0 = vm.parseJsonBool(json, ".wethIsToken0");

        (Currency c0, Currency c1) = wethIsToken0
            ? (Currency.wrap(address(weth)), Currency.wrap(address(usdc)))
            : (Currency.wrap(address(usdc)), Currency.wrap(address(weth)));
        key = PoolKey(c0, c1, 3000, 60, IHooks(address(hook)));
        ethUp = wethIsToken0 ? int24(1) : int24(-1);
        center = _current();
    }

    function _decide(int24 lower, int24 upper) internal {
        lower = _align(lower);
        upper = _align(upper);
        if (lower > upper) (lower, upper) = (upper, lower);
        // the simulation runs in one block; on-chain each tx gets its own
        vm.roll(block.number + 1);
        vm.broadcast(curatorKey);
        hook.rebalance(lower, upper);
    }

    // trading back and forth around a tick
    function _trade(int24 around, uint256 rounds) internal {
        for (uint256 i; i < rounds; i++) {
            _swapToTick(around + 90);
            _swapToTick(around - 90);
        }
        _swapToTick(around);
    }

    // ETH moves by `ethTicks` in steps, with trading at each step
    function _trend(int24 ethTicks, uint256 steps) internal {
        int24 start = _current();
        for (uint256 i = 1; i <= steps; i++) {
            int24 target = start + ethUp * ethTicks * int24(int256(i)) / int24(int256(steps));
            _swapToTick(target);
            _trade(target, 2);
        }
    }

    function _swapToTick(int24 tick) internal {
        uint160 target = TickMath.getSqrtPriceAtTick(tick);
        (uint160 current,,,) = manager.getSlot0(key.toId());
        if (target == current) return;
        vm.broadcast(lpKey);
        router.swap(
            key,
            IPoolManager.SwapParams({zeroForOne: target < current, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _current() internal view returns (int24 tick) {
        (, tick,,) = manager.getSlot0(key.toId());
    }

    function _ethTick(int24 ethTicks) internal view returns (int24) {
        return center + ethUp * ethTicks;
    }

    function _align(int24 tick) internal pure returns (int24) {
        int24 r = tick % 60;
        return r < 0 ? tick - r - 60 : tick - r;
    }

    function _deposit(uint256 usdcAmount, uint256 wethAmount) internal {
        if (wethIsToken0) hook.deposit(wethAmount, usdcAmount);
        else hook.deposit(usdcAmount, wethAmount);
    }
}
