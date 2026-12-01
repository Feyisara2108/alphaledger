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
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {HookAddressMiner} from "./utils/HookAddressMiner.sol";

// Deploys a full AlphaLedger demo stack: mock WETH/USDC, the hook, and a WETH/USDC pool at ~$3000.
// Uses an existing PoolManager if POOL_MANAGER is set, otherwise deploys one (local anvil).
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
        int24 center = d.wethIsToken0 ? ETH_3000_TICK : -ETH_3000_TICK;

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
        bytes memory args = abi.encode(manager, curator, lower, upper, PERFORMANCE_FEE_BPS, baseCapacity);
        (address expected, bytes32 salt) =
            HookAddressMiner.find(CREATE2_DEPLOYER, flags, type(AlphaLedgerHook).creationCode, args);

        hook = new AlphaLedgerHook{salt: salt}(manager, curator, lower, upper, PERFORMANCE_FEE_BPS, baseCapacity);
        require(address(hook) == expected, "hook address mismatch");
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
        string memory json = vm.serializeBool(obj, "wethIsToken0", d.wethIsToken0);

        string memory path = string.concat("./deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(json, path);
        console2.log("AlphaLedger hook:", d.hook);
        console2.log("Deployment written to", path);
    }
}
