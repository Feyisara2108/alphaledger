// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

contract MockFeed {
    int256 public answer;
    uint256 public updatedAt;

    function set(int256 a) external {
        answer = a;
        updatedAt = block.timestamp;
    }

    function decimals() external pure returns (uint8) {
        return 8;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, answer, updatedAt, updatedAt, 1);
    }
}

contract OracleTest is AlphaLedgerFixture {
    MockFeed feed;

    function setUp() public override {
        super.setUp();
        feed = new MockFeed();
        feed.set(1e8);
        hook = _deployWithOracle(0x5151, true);
        key = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        manager.initialize(key, SQRT_PRICE_1_1);
        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        hook.deposit(10e18, 10e18);
        _nextBlock();
    }

    function _deployWithOracle(uint256 salt, bool quotesToken0) internal returns (AlphaLedgerHook) {
        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ uint160(salt << 144)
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
                address(feed),
                quotesToken0,
                int24(600)
            ),
            flags
        );
        return AlphaLedgerHook(flags);
    }

    // a price pushed over several blocks slips past the same-block guard
    function _pushAcrossBlocks(int24 tick) internal {
        _swapToTick(tick / 2);
        _nextBlock();
        _swapToTick(tick);
        _nextBlock();
    }

    function test_oracleTickMatchesFeed() public {
        assertApproxEqAbs(hook.oracleTick(), 0, 1);
        feed.set(4e8);
        assertApproxEqAbs(hook.oracleTick(), 13863, 1);
    }

    function test_oracleTickInverted() public {
        AlphaLedgerHook inv = _deployWithOracle(0x6161, false);
        manager.initialize(PoolKey(currency0, currency1, 3000, 60, IHooks(address(inv))), SQRT_PRICE_1_1);
        feed.set(4e8);
        assertApproxEqAbs(inv.oracleTick(), -13863, 1);
    }

    function test_depositAllowedNearOracle() public {
        _pushAcrossBlocks(300);
        hook.deposit(1e18, 1e18);
    }

    function test_depositRefusedWhenPushedAwayOverBlocks() public {
        _pushAcrossBlocks(1200);
        vm.expectRevert(AlphaLedgerHook.PriceOffOracle.selector);
        hook.deposit(1e18, 1e18);
    }

    function test_rebalanceRefusedWhenPushedAwayOverBlocks() public {
        _pushAcrossBlocks(-1200);
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.PriceOffOracle.selector);
        hook.rebalance(-1800, -600);
    }

    function test_rebalanceFollowsRealMove() public {
        _pushAcrossBlocks(1200);
        feed.set(int256(1.12e8));
        vm.prank(curator);
        hook.rebalance(600, 1800);
    }

    function test_staleFeedBlocksDepositsAndDecisions() public {
        vm.warp(block.timestamp + 26 hours);
        vm.expectRevert(AlphaLedgerHook.OracleStale.selector);
        hook.deposit(1e18, 1e18);
        vm.prank(curator);
        vm.expectRevert(AlphaLedgerHook.OracleStale.selector);
        hook.rebalance(-1200, 1200);
    }

    function test_withdrawNeverBlockedByOracle() public {
        uint256 shares = hook.sharesOf(address(this));
        _pushAcrossBlocks(1200);
        hook.withdraw(shares / 2);
        vm.warp(block.timestamp + 26 hours);
        hook.withdraw(hook.sharesOf(address(this)));
        assertEq(hook.sharesOf(address(this)), 0);
    }
}
