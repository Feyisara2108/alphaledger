// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPointMathLib} from "solmate/src/utils/FixedPointMathLib.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {IChainlinkFeed} from "../src/interfaces/IChainlinkFeed.sol";
import {HookAddressMiner} from "./utils/HookAddressMiner.sol";

// Deploys a full AlphaLedger demo stack: mock WETH/USDC, the hook, and a WETH/USDC pool.
// Uses an existing PoolManager if POOL_MANAGER is set, otherwise deploys one (local anvil).
// With ORACLE set (Chainlink ETH / USD), the pool starts at the live ETH price and the hook checks it.
contract DeployScript is Script {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    uint256 constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    address constant ANVIL_ACCOUNT_1 = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;

    uint24 constant FEE = 3000;
    int24 constant TICK_SPACING = 60;
    int24 constant ETH_3000_TICK = 80040;
    int24 constant HALF_WIDTH = 1200;
    uint256 constant PERFORMANCE_FEE_BPS = 2000;
    // $10M of capacity, expressed in token1 (USDC, or WETH at ~$3000)
    uint256 constant BASE_CAPACITY_USD = 10_000_000e18;
    // ~6%: how far the pool may sit from Chainlink before deposits and rebalances are refused
    int24 constant DEFAULT_ORACLE_DEVIATION = 600;

    address oracle;

    struct Deployment {
        address manager;
        address hook;
        address swapRouter;
        address weth;
        address usdc;
        address curator;
        bool wethIsToken0;
    }

    Deployment d;

    function run() external {
        uint256 pk = vm.envOr("PRIVATE_KEY", ANVIL_KEY_0);
        address deployer = vm.addr(pk);
        // anvil's test keys are public, so off the local chain the curator defaults to your own wallet
        d.curator = block.chainid == 31337
            ? ANVIL_ACCOUNT_1
            : vm.addr(vm.envOr("CURATOR_PRIVATE_KEY", pk));

        vm.startBroadcast(pk);

        address managerAddr = vm.envOr("POOL_MANAGER", address(0));
        d.manager = managerAddr == address(0) ? address(new PoolManager(deployer)) : managerAddr;
        d.weth = address(new MockERC20("Mock Wrapped Ether", "WETH", 18));
        d.usdc = address(new MockERC20("Mock USD Coin", "USDC", 18));
        d.swapRouter = address(new PoolSwapTest(IPoolManager(d.manager)));
        d.wethIsToken0 = d.weth < d.usdc;

        _deployPool();
        _fund(deployer);

        vm.stopBroadcast();
        _writeDeployment();
    }

    function _deployPool() internal {
        (Currency c0, Currency c1) = d.wethIsToken0
            ? (Currency.wrap(d.weth), Currency.wrap(d.usdc))
            : (Currency.wrap(d.usdc), Currency.wrap(d.weth));
        oracle = vm.envOr("ORACLE", address(0));
        int24 center = oracle == address(0)
            ? (d.wethIsToken0 ? ETH_3000_TICK : -ETH_3000_TICK)
            : _align(_oracleTick());

        IPoolManager manager = IPoolManager(d.manager);
        d.hook = address(_deployHook(manager, d.curator, center - HALF_WIDTH, center + HALF_WIDTH));
        manager.initialize(PoolKey(c0, c1, FEE, TICK_SPACING, IHooks(d.hook)), TickMath.getSqrtPriceAtTick(center));
    }

    function _fund(address deployer) internal {
        MockERC20 weth = MockERC20(d.weth);
        MockERC20 usdc = MockERC20(d.usdc);
        weth.mint(deployer, 1_000_000e18);
        usdc.mint(deployer, 3_000_000_000e18);
        weth.mint(d.curator, 1_000e18);
        usdc.mint(d.curator, 3_000_000e18);
        weth.approve(d.hook, type(uint256).max);
        usdc.approve(d.hook, type(uint256).max);
        weth.approve(d.swapRouter, type(uint256).max);
        usdc.approve(d.swapRouter, type(uint256).max);
    }

    function _deployHook(IPoolManager manager, address curator, int24 lower, int24 upper)
        internal
        returns (AlphaLedgerHook hook)
    {
        uint160 flags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
        );
        uint256 baseCapacity = d.wethIsToken0 ? BASE_CAPACITY_USD : BASE_CAPACITY_USD / 3000;
        AlphaLedgerHook.OracleConfig memory cfg = AlphaLedgerHook.OracleConfig(
            oracle, d.wethIsToken0, int24(vm.envOr("ORACLE_MAX_DEVIATION", int256(DEFAULT_ORACLE_DEVIATION)))
        );
        bytes memory args = abi.encode(manager, curator, lower, upper, PERFORMANCE_FEE_BPS, baseCapacity, cfg);
        (address expected, bytes32 salt) =
            HookAddressMiner.find(CREATE2_DEPLOYER, flags, type(AlphaLedgerHook).creationCode, args);

        hook = new AlphaLedgerHook{salt: salt}(manager, curator, lower, upper, PERFORMANCE_FEE_BPS, baseCapacity, cfg);
        require(address(hook) == expected, "hook address mismatch");
    }

    // live ETH / USD as a pool tick (both mock tokens have 18 decimals)
    function _oracleTick() internal view returns (int24) {
        (, int256 answer,,,) = IChainlinkFeed(oracle).latestRoundData();
        uint256 scale = 10 ** IChainlinkFeed(oracle).decimals();
        uint256 priceX192 = d.wethIsToken0
            ? FullMath.mulDiv(uint256(answer), 1 << 192, scale)
            : FullMath.mulDiv(scale, 1 << 192, uint256(answer));
        return TickMath.getTickAtSqrtPrice(uint160(FixedPointMathLib.sqrt(priceX192)));
    }

    function _align(int24 tick) internal pure returns (int24) {
        int24 r = tick % TICK_SPACING;
        return r < 0 ? tick - r - TICK_SPACING : tick - r;
    }

    function _writeDeployment() internal {
        string memory obj = "deployment";
        vm.serializeUint(obj, "chainId", block.chainid);
        vm.serializeUint(obj, "startBlock", block.number);
        vm.serializeAddress(obj, "poolManager", d.manager);
        vm.serializeAddress(obj, "hook", d.hook);
        vm.serializeAddress(obj, "swapRouter", d.swapRouter);
        vm.serializeAddress(obj, "weth", d.weth);
        vm.serializeAddress(obj, "usdc", d.usdc);
        vm.serializeAddress(obj, "curator", d.curator);
        vm.serializeAddress(obj, "oracle", oracle);
        string memory json = vm.serializeBool(obj, "wethIsToken0", d.wethIsToken0);

        string memory path = string.concat("./deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(json, path);
        console2.log("AlphaLedger hook:", d.hook);
        console2.log("Deployment written to", path);
    }
}
