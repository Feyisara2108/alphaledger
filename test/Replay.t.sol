// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {AlphaMath} from "../src/libraries/AlphaMath.sol";
import {AlphaLedgerHook} from "../src/AlphaLedgerHook.sol";

// Replays one week of real ETH/USDC prices from the Unichain v4 0.05% pool (84,576 swaps,
// see backtest/) and lets four curator styles manage the vault along that exact path.
// Prices move by arbitrage to the real path, so fees are what that path would pay this vault.
contract ReplayTest is Test, Deployers {
    using StateLibrary for IPoolManager;

    enum Style {
        Passive,
        Recenter,
        Hyperactive,
        Trend
    }

    uint24 constant FEE = 500;
    int24 constant SPACING = 10;
    uint256 constant DEPOSIT = 100e18;

    bytes path;
    AlphaLedgerHook hook;
    // EXPORT_REPLAY=true writes each run to frontend/public/replay for the explorer
    bool exporting;
    string outFile;
    address curator = makeAddr("curator");

    uint128 twinLiquidity;
    uint256 twinIdle0;
    uint256 twinIdle1;
    uint256 twinFee0;
    uint256 twinFee1;

    function setUp() public {
        deployFreshManagerAndRouters();
        (currency0, currency1) = deployMintAndApprove2Currencies();
        path = vm.readFileBinary("backtest/data/path.bin");
        exporting = vm.envOr("EXPORT_REPLAY", false);
    }

    // doing nothing: HODL blames the vault for the falling market, AlphaLedger measures zero
    function test_replay_passive() public {
        _run(Style.Passive, 0x1001);
        assertLt(_vaultValue(), _valueAt(DEPOSIT, DEPOSIT), "HODL benchmark calls the idle vault a loser");
        assertLt(_abs(hook.valueAdded()), _vaultValue() / 1e9, "AlphaLedger: no value added or lost");
        assertEq(hook.sharesOf(curator), 0);
    }

    // recentering won 4 of 10 decisions locally, but piled into ETH as it fell: net harm, no pay
    function test_replay_recenter() public {
        _run(Style.Recenter, 0x1002);
        assertGt(hook.cumulativeAlpha(), 0, "decisions look fine one at a time");
        assertLt(hook.valueAdded(), 0, "but the vault ended below its never-acted self");
        assertEq(hook.sharesOf(curator), 0, "so the curator is not paid");
    }

    function test_replay_hyperactive() public {
        _run(Style.Hyperactive, 0x1003);
        assertLt(hook.valueAdded(), 0);
        assertEq(hook.capacity(), hook.baseCapacity(), "no extra capital for a losing record");
    }

    function test_replay_trend() public {
        _run(Style.Trend, 0x1004);
        assertLt(hook.valueAdded(), 0);
        assertEq(hook.sharesOf(curator), 0);
    }

    function _run(Style style, uint256 salt) internal {
        int24 half = style == Style.Hyperactive ? int24(60) : int24(300);
        _deploy(salt, -half, half);
        hook.deposit(DEPOSIT, DEPOSIT);
        _openTwin();
        _startExport(style, half);

        uint256 steps = path.length / 3;
        for (uint256 i; i < steps; i++) {
            vm.roll(block.number + 1);
            if (style != Style.Passive) _curate(style, half, i);
            _move(_tickAt(i));
            if (exporting && (i % 40 == 0 || i == steps - 1)) {
                _write(string.concat("p,", vm.toString(i), ",", vm.toString(_tickAt(i))));
            }
        }

        // an LP action settles the last open decision
        vm.roll(block.number + 1);
        hook.withdraw(1);
        _report(style);
        if (exporting) _write(string.concat("f,", vm.toString(steps), ",", _state()));
    }

    function _startExport(Style style, int24 half) internal {
        if (!exporting) return;
        string[4] memory names = ["passive", "recenter", "hyperactive", "trend"];
        outFile = string.concat("frontend/public/replay/", names[uint256(style)], ".csv");
        if (vm.exists(outFile)) vm.removeFile(outFile);
        _write("# kind,step,...; values in wei of token1; see test/Replay.t.sol");
        _write(string.concat("r,0,", vm.toString(-half), ",", vm.toString(half)));
    }

    // vault, never-acted vault, HODL, full-range twin, then the hook's record
    function _state() internal view returns (string memory) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        (int24 pl, int24 pu, uint128 pL, uint256 i0, uint256 i1, uint256 f0, uint256 f1) = hook.passive();
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(pl), TickMath.getSqrtPriceAtTick(pu), pL
        );
        uint256 never = AlphaMath.valueInToken1(a0 + i0 + f0, a1 + i1 + f1, sqrtPriceX96);
        string memory values = string.concat(
            vm.toString(_vaultValue()),
            ",",
            vm.toString(never),
            ",",
            vm.toString(_valueAt(DEPOSIT, DEPOSIT)),
            ",",
            vm.toString(_twinValue())
        );
        string memory record = string.concat(
            vm.toString(hook.lastAlpha()),
            ",",
            vm.toString(hook.cumulativeAlpha()),
            ",",
            vm.toString(hook.valueAdded()),
            ",",
            vm.toString(hook.curatorDecisions()),
            ",",
            vm.toString(hook.winningDecisions()),
            ",",
            vm.toString(hook.sharesOf(curator) * 1_000_000 / hook.totalShares())
        );
        return string.concat(values, ",", record);
    }

    function _write(string memory line) internal {
        vm.writeLine(outFile, line);
    }

    function _curate(Style style, int24 half, uint256 step) internal {
        (, int24 tick,,) = manager.getSlot0(key.toId());
        int24 lower = hook.tickLower();
        int24 upper = hook.tickUpper();
        if (tick >= lower && tick < upper) return;

        int24 newLower = _floor(tick) - half;
        int24 newUpper = _floor(tick) + half;
        if (style == Style.Trend) {
            // most of the range on the side the price is moving towards
            if (tick < lower) (newLower, newUpper) = (_floor(tick) - half * 3 / 2, _floor(tick) + half / 2);
            else (newLower, newUpper) = (_floor(tick) - half / 2, _floor(tick) + half * 3 / 2);
            newLower = _floor(newLower);
            newUpper = _floor(newUpper);
        }
        uint256 before = hook.curatorDecisions();
        vm.prank(curator);
        hook.rebalance(newLower, newUpper);
        if (exporting) {
            // d,step,tick,newLower,newUpper,credited,<state>
            _write(
                string.concat(
                    "d,",
                    vm.toString(step),
                    ",",
                    vm.toString(tick),
                    ",",
                    vm.toString(newLower),
                    ",",
                    vm.toString(newUpper),
                    ",",
                    hook.curatorDecisions() > before ? "1," : "0,",
                    _state()
                )
            );
        }
    }

    function _report(Style style) internal view {
        string[4] memory names = ["passive", "recenter", "hyperactive", "trend"];
        uint256 vault = _vaultValue();
        uint256 hodl = _valueAt(DEPOSIT, DEPOSIT);
        uint256 twin = _twinValue();
        int256 alphaBps = hook.cumulativeAlpha() * 10_000 / int256(vault);
        int256 hodlBps = (int256(vault) - int256(hodl)) * 10_000 / int256(hodl);
        int256 twinBps = (int256(vault) - int256(twin)) * 10_000 / int256(twin);

        console2.log("curator", names[uint256(style)]);
        console2.log("  decisions settled", hook.curatorDecisions());
        console2.log("  winning decisions", hook.winningDecisions());
        console2.log("  sum of decision alphas (bps)", alphaBps);
        console2.log("  value added vs never acting (bps)", hook.valueAdded() * 10_000 / int256(vault));
        console2.log("  vs HODL (bps)", hodlBps);
        console2.log("  vs full-range (bps)", twinBps);
        console2.log("  curator fee shares (bps of supply)", hook.sharesOf(curator) * 10_000 / hook.totalShares());
    }

    // ---- pool ----

    function _deploy(uint256 salt, int24 lower, int24 upper) internal {
        address flags = address(
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                    | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
            ) ^ uint160(salt << 144)
        );
        deployCodeTo(
            "AlphaLedgerHook.sol:AlphaLedgerHook",
            abi.encode(
                manager, curator, lower, upper, uint256(2000), uint256(1_000_000e18), address(0), false, int24(0)
            ),
            flags
        );
        hook = AlphaLedgerHook(flags);
        key = PoolKey(currency0, currency1, FEE, SPACING, IHooks(flags));
        manager.initialize(key, SQRT_PRICE_1_1);
        MockERC20(Currency.unwrap(currency0)).approve(flags, type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(flags, type(uint256).max);
    }

    // follow the real price path; the full-range twin earns its fee along the same path
    function _move(int24 tick) internal {
        uint160 target = TickMath.getSqrtPriceAtTick(tick);
        (uint160 current,,,) = manager.getSlot0(key.toId());
        if (target == current) return;
        swapRouter.swap(
            key,
            IPoolManager.SwapParams({zeroForOne: target < current, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        (uint160 sqrtAfter,,,) = manager.getSlot0(key.toId());
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(current, sqrtAfter, _sqrtMin(), _sqrtMax(), twinLiquidity, FEE);
        twinFee0 += f0;
        twinFee1 += f1;
    }

    function _tickAt(uint256 i) internal view returns (int24) {
        uint256 o = i * 3;
        uint24 raw = (uint24(uint8(path[o])) << 16) | (uint24(uint8(path[o + 1])) << 8) | uint24(uint8(path[o + 2]));
        return int24(raw);
    }

    function _abs(int256 x) internal pure returns (uint256) {
        return uint256(x < 0 ? -x : x);
    }

    function _floor(int24 tick) internal pure returns (int24) {
        int24 r = tick % SPACING;
        return r < 0 ? tick - r - SPACING : tick - r;
    }

    // ---- valuation ----

    function _vaultValue() internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(hook.tickLower()),
            TickMath.getSqrtPriceAtTick(hook.tickUpper()),
            hook.liquidity()
        );
        return AlphaMath.valueInToken1(
            a0 + currency0.balanceOf(address(hook)), a1 + currency1.balanceOf(address(hook)), sqrtPriceX96
        );
    }

    function _valueAt(uint256 amount0, uint256 amount1) internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        return AlphaMath.valueInToken1(amount0, amount1, sqrtPriceX96);
    }

    function _openTwin() internal {
        twinLiquidity =
            LiquidityAmounts.getLiquidityForAmounts(SQRT_PRICE_1_1, _sqrtMin(), _sqrtMax(), DEPOSIT, DEPOSIT);
        (uint256 used0, uint256 used1) =
            AlphaMath.amountsForLiquidity(SQRT_PRICE_1_1, _sqrtMin(), _sqrtMax(), twinLiquidity);
        twinIdle0 = DEPOSIT - used0;
        twinIdle1 = DEPOSIT - used1;
    }

    function _twinValue() internal view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(sqrtPriceX96, _sqrtMin(), _sqrtMax(), twinLiquidity);
        return AlphaMath.valueInToken1(a0 + twinIdle0 + twinFee0, a1 + twinIdle1 + twinFee1, sqrtPriceX96);
    }

    function _sqrtMin() internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(SPACING));
    }

    function _sqrtMax() internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(SPACING));
    }
}
