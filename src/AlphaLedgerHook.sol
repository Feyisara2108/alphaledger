// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPointMathLib} from "solmate/src/utils/FixedPointMathLib.sol";
import {AlphaMath} from "./libraries/AlphaMath.sol";
import {IChainlinkFeed} from "./interfaces/IChainlinkFeed.sol";

contract AlphaLedgerHook is IHooks, IUnlockCallback {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using LPFeeLibrary for uint24;

    error NotPoolManager();
    error NotCurator();
    error OnlyVaultLiquidity();
    error PoolAlreadyBound();
    error PoolNotBound();
    error UnsupportedPool();
    error InvalidTicks();
    error ZeroShares();
    error InsufficientShares();
    error HookNotImplemented();
    error CapacityExceeded();
    error InvalidFee();
    error SameRange();
    error PriceManipulated();
    error Reentrancy();
    error ZeroAddress();
    error OracleStale();
    error PriceOffOracle();

    event DecisionOpened(
        uint256 indexed id, int24 tickLower, int24 tickUpper, int24 shadowLower, int24 shadowUpper, uint128 liquidity
    );
    event DecisionSettled(uint256 indexed id, int256 alpha, uint256 realValue, uint256 shadowValue, int256 valueAdded);
    event Deposit(address indexed owner, uint256 amount0, uint256 amount1, uint256 shares);
    event Withdraw(address indexed owner, uint256 amount0, uint256 amount1, uint256 shares);
    event PerformanceFeePaid(uint256 feeValue, uint256 shares, int256 highWaterMark);
    event ReputationUpdated(uint256 curatorDecisions, uint256 winningDecisions, uint256 capacity);

    // feed: Chainlink price of one token in the other (e.g. ETH / USD); address(0) turns the check off
    struct OracleConfig {
        address feed;
        bool quotesToken0;
        int24 maxDeviation;
    }

    struct Shadow {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
        uint256 idle0;
        uint256 idle1;
        uint256 fee0;
        uint256 fee1;
    }

    uint256 internal constant DEAD_SHARES = 1000;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant MAX_FEE_BPS = 3000;
    uint256 internal constant MIN_TRACK_RECORD = 3;
    // max price move (~2%) allowed inside the current block before vault actions are refused
    int24 public constant MAX_TICK_DEVIATION = 200;
    // transient slot holding the pool price right before a swap
    uint256 internal constant PRE_SWAP_PRICE_SLOT = 0x8c1e1f5d4b6a1f3c7a2e9d0b5c4f3e2a1d0c9b8a7f6e5d4c3b2a1908f7e6d5c4;
    // Chainlink's ETH / USD heartbeat is 24h; allow an hour of slack
    uint256 public constant ORACLE_MAX_AGE = 25 hours;
    uint256 internal constant LOCK_SLOT = 0x3b1f6a0e2d9c8b7a6f5e4d3c2b1a0f9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a;

    IPoolManager public immutable poolManager;
    address public immutable curator;
    uint256 public immutable performanceFeeBps;
    uint256 public immutable baseCapacity;
    address public immutable oracle;
    bool public immutable oracleQuotesToken0;
    int24 public immutable maxOracleDeviation;

    PoolKey public poolKey;
    bool public poolBound;

    int24 public tickLower;
    int24 public tickUpper;
    uint128 public liquidity;

    Shadow public shadow;
    // the vault as if the curator had never acted: the starting range, with LP flows applied
    Shadow public passive;
    // vault value minus the never-acted vault, at the last settlement; the performance fee is based on this
    int256 public valueAdded;
    bool public decisionOpen;
    uint256 public decisionCount;
    bool public openIsCuratorDecision;
    int256 public cumulativeAlpha;
    int256 public lastAlpha;
    int256 public highWaterMark;
    uint256 public curatorDecisions;
    uint256 public winningDecisions;

    // pool tick at the start of the latest block that had a swap
    uint64 public observedBlock;
    int24 public blockStartTick;

    uint8 internal decimals0;
    uint8 internal decimals1;
    uint8 internal feedDecimals;

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;

    constructor(
        IPoolManager _poolManager,
        address _curator,
        int24 _tickLower,
        int24 _tickUpper,
        uint256 _performanceFeeBps,
        uint256 _baseCapacity,
        OracleConfig memory _oracle
    ) {
        if (_performanceFeeBps > MAX_FEE_BPS) revert InvalidFee();
        if (_curator == address(0)) revert ZeroAddress();
        poolManager = _poolManager;
        curator = _curator;
        performanceFeeBps = _performanceFeeBps;
        baseCapacity = _baseCapacity;
        oracle = _oracle.feed;
        oracleQuotesToken0 = _oracle.quotesToken0;
        maxOracleDeviation = _oracle.maxDeviation;
        tickLower = _tickLower;
        tickUpper = _tickUpper;
        passive.tickLower = _tickLower;
        passive.tickUpper = _tickUpper;
        Hooks.validateHookPermissions(this, getHookPermissions());
    }

    // tokens with transfer callbacks can't re-enter vault actions
    modifier nonReentrant() {
        assembly ("memory-safe") {
            if tload(LOCK_SLOT) {
                mstore(0, 0xab143c06)
                revert(0x1c, 0x04)
            }
            tstore(LOCK_SLOT, 1)
        }
        _;
        assembly ("memory-safe") {
            tstore(LOCK_SLOT, 0)
        }
    }

    modifier onlyPoolManager() {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        _;
    }

    function getHookPermissions() public pure returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: true,
            afterInitialize: false,
            beforeAddLiquidity: true,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: true,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    // ---- LP actions ----

    function deposit(uint256 amount0, uint256 amount1) external nonReentrant returns (uint256 shares) {
        if (!poolBound) revert PoolNotBound();
        _checkPrice();
        _checkOracle();
        _closeDecision();

        uint160 sqrtPriceX96 = _sqrtPrice();
        (uint256 bal0, uint256 bal1) = _balances();
        uint256 valueBefore = AlphaMath.valueInToken1(bal0, bal1, sqrtPriceX96);
        uint256 depositValue = AlphaMath.valueInToken1(amount0, amount1, sqrtPriceX96);
        if (valueBefore + depositValue > capacity()) revert CapacityExceeded();

        if (amount0 > 0) {
            SafeTransferLib.safeTransferFrom(
                ERC20(Currency.unwrap(poolKey.currency0)), msg.sender, address(this), amount0
            );
        }
        if (amount1 > 0) {
            SafeTransferLib.safeTransferFrom(
                ERC20(Currency.unwrap(poolKey.currency1)), msg.sender, address(this), amount1
            );
        }

        if (totalShares == 0) {
            if (depositValue <= DEAD_SHARES) revert ZeroShares();
            shares = depositValue - DEAD_SHARES;
            totalShares = DEAD_SHARES;
        } else {
            shares = depositValue * totalShares / valueBefore;
        }
        if (shares == 0) revert ZeroShares();

        totalShares += shares;
        sharesOf[msg.sender] += shares;
        emit Deposit(msg.sender, amount0, amount1, shares);

        _rebasePassive(amount0, amount1, 1, 1);

        _openDecision(tickLower, tickUpper, tickLower, tickUpper);
    }

    function withdraw(uint256 shares) external nonReentrant returns (uint256 amount0, uint256 amount1) {
        if (shares == 0 || sharesOf[msg.sender] < shares) revert InsufficientShares();
        _checkPrice();
        _closeDecision();

        (uint256 bal0, uint256 bal1) = _balances();
        amount0 = bal0 * shares / totalShares;
        amount1 = bal1 * shares / totalShares;

        // the never-acted vault and the fee baseline shrink with the withdrawal
        uint256 keep = totalShares - shares;
        _rebasePassive(0, 0, keep, totalShares);
        highWaterMark = highWaterMark * int256(keep) / int256(totalShares);
        valueAdded = valueAdded * int256(keep) / int256(totalShares);

        sharesOf[msg.sender] -= shares;
        totalShares -= shares;

        if (amount0 > 0) poolKey.currency0.transfer(msg.sender, amount0);
        if (amount1 > 0) poolKey.currency1.transfer(msg.sender, amount1);
        emit Withdraw(msg.sender, amount0, amount1, shares);

        _openDecision(tickLower, tickUpper, tickLower, tickUpper);
    }

    // ---- curator action ----

    function rebalance(int24 newLower, int24 newUpper) external nonReentrant {
        if (msg.sender != curator) revert NotCurator();
        if (!poolBound) revert PoolNotBound();
        _checkTicks(newLower, newUpper, poolKey.tickSpacing);
        // a no-op "decision" would let a curator farm wins from rounding dust
        if (newLower == tickLower && newUpper == tickUpper) revert SameRange();
        _checkPrice();
        _checkOracle();

        _closeDecision();
        int24 oldLower = tickLower;
        int24 oldUpper = tickUpper;
        tickLower = newLower;
        tickUpper = newUpper;
        _openDecision(newLower, newUpper, oldLower, oldUpper);
        openIsCuratorDecision = true;
    }

    // ---- reputation ----

    // capital the vault accepts grows only with a proven, profitable track record
    function capacity() public view returns (uint256) {
        if (curatorDecisions < MIN_TRACK_RECORD || cumulativeAlpha <= 0 || valueAdded <= 0) return baseCapacity;
        uint256 winRate = winningDecisions * BPS / curatorDecisions;
        if (winRate >= 7000) return baseCapacity * 4;
        if (winRate >= 5000) return baseCapacity * 2;
        return baseCapacity;
    }

    // ---- decisions ----

    // the shadow is the previous range funded with the same holdings, i.e. "what if the curator did nothing"
    function _openDecision(int24 lower, int24 upper, int24 shLower, int24 shUpper) internal {
        uint160 sqrtPriceX96 = _sqrtPrice();
        (uint256 bal0, uint256 bal1) = _balances();
        if (bal0 == 0 && bal1 == 0) return;

        uint128 realLiquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), bal0, bal1
        );
        if (realLiquidity > 0) _modifyLiquidity(lower, upper, int256(uint256(realLiquidity)));
        liquidity = realLiquidity;

        uint160 shSqrtLower = TickMath.getSqrtPriceAtTick(shLower);
        uint160 shSqrtUpper = TickMath.getSqrtPriceAtTick(shUpper);
        uint128 shLiquidity =
            LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, shSqrtLower, shSqrtUpper, bal0, bal1);
        (uint256 used0, uint256 used1) =
            AlphaMath.amountsForLiquidity(sqrtPriceX96, shSqrtLower, shSqrtUpper, shLiquidity);

        shadow = Shadow({
            tickLower: shLower,
            tickUpper: shUpper,
            liquidity: shLiquidity,
            idle0: bal0 - used0,
            idle1: bal1 - used1,
            fee0: 0,
            fee1: 0
        });
        decisionOpen = true;
        openIsCuratorDecision = false;
        decisionCount++;
        emit DecisionOpened(decisionCount, lower, upper, shLower, shUpper, realLiquidity);
    }

    function _closeDecision() internal {
        if (!decisionOpen) return;
        if (liquidity > 0) {
            _modifyLiquidity(tickLower, tickUpper, -int256(uint256(liquidity)));
            liquidity = 0;
        }

        uint160 sqrtPriceX96 = _sqrtPrice();
        (uint256 bal0, uint256 bal1) = _balances();
        uint256 realValue = AlphaMath.valueInToken1(bal0, bal1, sqrtPriceX96);

        uint256 shadowValue = _shadowValue(shadow, sqrtPriceX96);
        int256 alpha = int256(realValue) - int256(shadowValue);
        lastAlpha = alpha;
        valueAdded = int256(realValue) - int256(_shadowValue(passive, sqrtPriceX96));
        decisionOpen = false;
        emit DecisionSettled(decisionCount, alpha, realValue, shadowValue, valueAdded);

        // only the curator's own decisions are credited; LP deposits/withdrawals just reset the window
        if (openIsCuratorDecision) {
            cumulativeAlpha += alpha;
            curatorDecisions++;
            if (alpha > 0) winningDecisions++;
            emit ReputationUpdated(curatorDecisions, winningDecisions, capacity());
            // fees are only charged on the curator's own settlements, so LP activity can't trigger them
            _chargePerformanceFee(realValue);
        }
    }

    // fee only on value added over the never-acted vault, above the previous peak,
    // paid as new shares so LPs are diluted, not drained
    function _chargePerformanceFee(uint256 vaultValue) internal {
        if (valueAdded <= highWaterMark) return;
        uint256 gain = uint256(valueAdded - highWaterMark);
        highWaterMark = valueAdded;

        uint256 feeValue = gain * performanceFeeBps / BPS;
        if (feeValue == 0 || feeValue >= vaultValue || totalShares == 0) return;

        uint256 feeShares = feeValue * totalShares / (vaultValue - feeValue);
        totalShares += feeShares;
        sharesOf[curator] += feeShares;
        emit PerformanceFeePaid(feeValue, feeShares, highWaterMark);
    }

    // ---- hooks ----

    function beforeInitialize(address, PoolKey calldata key, uint160) external onlyPoolManager returns (bytes4) {
        if (poolBound) revert PoolAlreadyBound();
        if (key.fee.isDynamicFee() || key.currency0.isAddressZero()) revert UnsupportedPool();
        _checkTicks(tickLower, tickUpper, key.tickSpacing);
        poolKey = key;
        poolBound = true;
        if (oracle != address(0)) {
            decimals0 = ERC20(Currency.unwrap(key.currency0)).decimals();
            decimals1 = ERC20(Currency.unwrap(key.currency1)).decimals();
            feedDecimals = IChainlinkFeed(oracle).decimals();
        }
        return IHooks.beforeInitialize.selector;
    }

    function beforeAddLiquidity(
        address sender,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external view onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert OnlyVaultLiquidity();
        return IHooks.beforeAddLiquidity.selector;
    }

    function beforeRemoveLiquidity(
        address sender,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external view onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert OnlyVaultLiquidity();
        return IHooks.beforeRemoveLiquidity.selector;
    }

    function beforeSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        (uint160 sqrtPriceX96, int24 tick,,) = poolManager.getSlot0(key.toId());
        assembly ("memory-safe") {
            tstore(PRE_SWAP_PRICE_SLOT, sqrtPriceX96)
        }
        if (observedBlock != block.number) {
            observedBlock = uint64(block.number);
            blockStartTick = tick;
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata, BalanceDelta, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, int128)
    {
        uint160 before;
        assembly ("memory-safe") {
            before := tload(PRE_SWAP_PRICE_SLOT)
        }
        (uint160 sqrtAfterX96,,,) = poolManager.getSlot0(key.toId());
        if (decisionOpen) _accrueShadowFee(shadow, before, sqrtAfterX96, key.fee);
        if (passive.liquidity > 0) _accrueShadowFee(passive, before, sqrtAfterX96, key.fee);
        return (IHooks.afterSwap.selector, 0);
    }

    function _accrueShadowFee(Shadow storage s, uint160 sqrtBeforeX96, uint160 sqrtAfterX96, uint24 fee) internal {
        (uint256 f0, uint256 f1) = AlphaMath.shadowFee(
            sqrtBeforeX96,
            sqrtAfterX96,
            TickMath.getSqrtPriceAtTick(s.tickLower),
            TickMath.getSqrtPriceAtTick(s.tickUpper),
            s.liquidity,
            fee
        );
        s.fee0 += f0;
        s.fee1 += f1;
    }

    function _shadowHoldings(Shadow memory s, uint160 sqrtPriceX96) internal pure returns (uint256, uint256) {
        (uint256 a0, uint256 a1) = AlphaMath.amountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(s.tickLower),
            TickMath.getSqrtPriceAtTick(s.tickUpper),
            s.liquidity
        );
        return (a0 + s.idle0 + s.fee0, a1 + s.idle1 + s.fee1);
    }

    function _shadowValue(Shadow memory s, uint160 sqrtPriceX96) internal pure returns (uint256) {
        (uint256 h0, uint256 h1) = _shadowHoldings(s, sqrtPriceX96);
        return AlphaMath.valueInToken1(h0, h1, sqrtPriceX96);
    }

    // apply an LP flow to the never-acted vault and redeploy it in its range, as the real vault does
    function _rebasePassive(uint256 add0, uint256 add1, uint256 keepNum, uint256 keepDen) internal {
        uint160 sqrtPriceX96 = _sqrtPrice();
        Shadow memory p = passive;
        (uint256 h0, uint256 h1) = _shadowHoldings(p, sqrtPriceX96);
        h0 = h0 * keepNum / keepDen + add0;
        h1 = h1 * keepNum / keepDen + add1;

        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(p.tickLower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(p.tickUpper);
        uint128 l = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, h0, h1);
        (uint256 used0, uint256 used1) = AlphaMath.amountsForLiquidity(sqrtPriceX96, sqrtLower, sqrtUpper, l);
        passive = Shadow(p.tickLower, p.tickUpper, l, h0 - used0, h1 - used1, 0, 0);
    }

    // ---- pool manager plumbing ----

    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        (int24 lower, int24 upper, int256 liquidityDelta) = abi.decode(data, (int24, int24, int256));
        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: lower, tickUpper: upper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
        _resolve(poolKey.currency0, delta.amount0());
        _resolve(poolKey.currency1, delta.amount1());
        return "";
    }

    function _modifyLiquidity(int24 lower, int24 upper, int256 liquidityDelta) internal {
        poolManager.unlock(abi.encode(lower, upper, liquidityDelta));
    }

    function _resolve(Currency currency, int128 amount) internal {
        if (amount < 0) {
            poolManager.sync(currency);
            currency.transfer(address(poolManager), uint256(uint128(-amount)));
            poolManager.settle();
        } else if (amount > 0) {
            poolManager.take(currency, address(this), uint256(uint128(amount)));
        }
    }

    // settlement and share pricing use the pool price, so refuse to act right after a large same-block move (sandwich)
    function _checkPrice() internal view {
        if (observedBlock != block.number) return;
        (, int24 tick,,) = poolManager.getSlot0(poolKey.toId());
        int24 moved = tick - blockStartTick;
        if (moved > MAX_TICK_DEVIATION || moved < -MAX_TICK_DEVIATION) revert PriceManipulated();
    }

    // the Chainlink price expressed as a pool tick
    function oracleTick() public view returns (int24) {
        (, int256 answer,, uint256 updatedAt,) = IChainlinkFeed(oracle).latestRoundData();
        if (answer <= 0 || block.timestamp > updatedAt + ORACLE_MAX_AGE) revert OracleStale();
        uint256 num;
        uint256 den;
        if (oracleQuotesToken0) {
            num = uint256(answer) * 10 ** decimals1;
            den = 10 ** (uint256(feedDecimals) + decimals0);
        } else {
            num = 10 ** (uint256(feedDecimals) + decimals1);
            den = uint256(answer) * 10 ** decimals0;
        }
        uint256 sqrtPriceX96 = FixedPointMathLib.sqrt(FullMath.mulDiv(num, 1 << 192, den));
        if (sqrtPriceX96 < TickMath.MIN_SQRT_PRICE) sqrtPriceX96 = TickMath.MIN_SQRT_PRICE;
        if (sqrtPriceX96 >= TickMath.MAX_SQRT_PRICE) sqrtPriceX96 = TickMath.MAX_SQRT_PRICE - 1;
        return TickMath.getTickAtSqrtPrice(uint160(sqrtPriceX96));
    }

    // the same-block guard can't see a price pushed over several blocks, so new money and new
    // decisions also need the pool near Chainlink; withdrawals skip this so a bad feed never locks funds
    function _checkOracle() internal view {
        if (oracle == address(0)) return;
        (, int24 tick,,) = poolManager.getSlot0(poolKey.toId());
        int24 diff = tick - oracleTick();
        if (diff > maxOracleDeviation || diff < -maxOracleDeviation) revert PriceOffOracle();
    }

    function _sqrtPrice() internal view returns (uint160 sqrtPriceX96) {
        (sqrtPriceX96,,,) = poolManager.getSlot0(poolKey.toId());
    }

    function _balances() internal view returns (uint256, uint256) {
        return (poolKey.currency0.balanceOfSelf(), poolKey.currency1.balanceOfSelf());
    }

    function _checkTicks(int24 lower, int24 upper, int24 spacing) internal pure {
        if (lower >= upper || lower < TickMath.MIN_TICK || upper > TickMath.MAX_TICK) revert InvalidTicks();
        if (lower % spacing != 0 || upper % spacing != 0) revert InvalidTicks();
    }

    // ---- unused hooks ----

    function afterInitialize(address, PoolKey calldata, uint160, int24) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }
}
