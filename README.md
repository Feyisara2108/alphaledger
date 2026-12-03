# AlphaLedger

**Proof-of-Skill for Curated Liquidity on Uniswap v4**

> UHI11 Hookathon · Theme: Active Management and Curated Liquidity

**Live app:** [alphaledger-topaz.vercel.app](https://alphaledger-topaz.vercel.app) · **Slides:** [alphaledger-topaz.vercel.app/#/deck](https://alphaledger-topaz.vercel.app/#/deck) · **Hook on Unichain Sepolia:** [`0x2ae6…6AC0`](https://sepolia.uniscan.xyz/address/0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0)

AlphaLedger is a Uniswap v4 hook that measures the value of **every curator decision** on-chain, pays curators only for the value they add over doing nothing, and lets capital flow to the curators who earn it.

Other curator-scoring designs ask *"did the vault beat a benchmark?"* AlphaLedger asks *"which of the curator's decisions helped, and which hurt?"*, and needs no benchmark to answer.

---

## The problem

- Most active LP management underperforms simply holding the tokens, yet curators charge fees regardless.
- LPs can't tell whether a curator's *decisions* helped or hurt.
- Scoring curators against **HODL** doesn't fix this. It measures the market's direction, not skill: in a falling market almost every LP position loses to HODL, so good curators look bad; in a quiet market a curator who does nothing looks fine.

## How it works

The hook keeps two zero-capital **shadows** of the vault and marks both along the real price path on every swap, crediting each the fee it would have earned:

| Shadow | What it is | What it answers |
|---|---|---|
| **Decision shadow** | The range the curator just left, funded with the same holdings | *Did this move help?* → the decision's **alpha** |
| **Never-acted vault** | The vault's starting range, never rebalanced, with the same deposits and withdrawals | *Has the curator added value at all?* → **value added** |

```
alpha        = value(vault) − value(decision shadow)    per decision, the explanation
value added  = value(vault) − value(never-acted vault)  in total, what the curator is paid on
               all valued at the same price, fees included
```

Both comparisons are against the curator's own alternative, **not doing it**, so no external benchmark is needed.

1. **Only the hook can add or remove liquidity** in its pool, so every decision is recorded and none can bypass the ledger.
2. **`beforeSwap`** stores the pre-swap price in transient storage; **`afterSwap`** credits both shadows the fee they would have earned from that swap.
3. **`rebalance()`** settles the open decision, records its alpha on-chain and opens the next one.
4. **Performance fee:** the curator earns a share of **value added**, only above a **high-water mark**, only when one of its own decisions settles, paid as newly minted vault shares (LPs are diluted, never drained).
5. **Reputation:** after a minimum track record, a winning decision rate *and* positive value added unlock more vault **capacity**, so capital follows proven skill.

Why two shadows? Each decision's alpha covers its own window. A sequence of moves that each look fine can still leave the vault worse off, for example by piling into a falling asset that keeps falling after the window closes. The real-data replay below caught exactly this, so pay is based on the total.

### Hook permissions
| Hook | Use |
|---|---|
| `beforeInitialize` | Binds the hook to one static-fee ERC-20 pool |
| `beforeAddLiquidity` / `beforeRemoveLiquidity` | Only the vault can change liquidity |
| `beforeSwap` / `afterSwap` | Shadow fee accrual along the real price path |

No dynamic fees, no custom curve, no swap deltas: **swaps route through the pool like any standard Uniswap v4 pool.**

## Evidence

### The measurement is exact when nothing changes
If the curator keeps the same range, the shadow equals the real position and AlphaLedger measures **~10 wei of alpha on a 20-token vault**: the shadow's fee model matches the fees Uniswap actually paid. (`test_holdDecisionHasNearZeroAlpha`)

### A real week of Unichain prices
`backtest/` downloads every swap of the **Unichain ETH/USDC 0.05% v4 pool** over 7 days (**84,576 swaps**, blocks 64,707,986 to 65,312,951; ETH fell from $1,742 to $1,643). `test/Replay.t.sol` drives the vault along that exact price path (42,235 block-level moves) under four curator styles:

| Curator | Decisions (wins) | vs HODL | **AlphaLedger value added** | Paid? |
|---|---|---|---|---|
| Passive: ±3% range, never touched | 0 | −0.66% | **0** | No |
| Recenter: ±3%, recentred when out of range | 10 (4) | −1.82% | **−1.18%** | No |
| Trend: range tilted toward the move | 9 (4) | −1.82% | **−1.18%** | No |
| Hyperactive: ±0.6%, chases every move | 175 (103) | −2.50% | **−0.61%** | Tiny early fee* |

- **HODL blames the idle vault −0.66% for a falling market.** AlphaLedger measures it at 0, because no decision was made.
- **AlphaLedger splits the loss.** For Recenter, −1.82% = −0.66% (market and starting range) + −1.18% (the curator's decisions). Only the curator's part counts against the curator.
- **Decision alphas explain, value added pays.** Recenter's decisions summed to +0.36% one at a time, but repeatedly recentring into a falling ETH price left the vault 1.18% below its never-acted self. Pay follows the total, so it earns nothing.
- **The sandwich guard never triggered.** The largest real one-block move all week was 82 ticks, under the 200-tick limit.

\*The hyperactive curator was briefly ahead early and was paid then. Under a high-water mark, fees already paid aren't clawed back (see Limitations).

```bash
python3 backtest/fetch_swaps.py 7      # re-download (public RPC)
python3 backtest/prepare_path.py       # -> backtest/data/path.bin
forge test --match-contract ReplayTest -vv
```

### Benchmarks misjudge curators; AlphaLedger doesn't
Other curator-scoring designs compare the vault with a benchmark: **holding the tokens (HODL)** or a **passive full-range position**. `test/Benchmarks.t.sol` runs both benchmarks alongside AlphaLedger on the same price path (20-token vault, values in token1):

| Scenario | vs HODL | vs full-range | AlphaLedger | Truth |
|---|---|---|---|---|
| Curator widens the range away from trading | **+0.21** (pay) | **+0.19** (pay) | **−0.40** (no fee) | The decision lost money |
| Curator does nothing in a quiet market | **+0.61** (pay) | **+0.59** (pay) | **0** (no fee) | No skill was used |
| One epoch: a good move (+0.34), then a bad one (−0.47) | — | **+0.50** (pay) | **+0.34 / −0.47**, net −0.13 | One decision helped, one hurt |

Benchmarks pay for the range being concentrated, not for the curator's choices. AlphaLedger credits only the value each decision added over not making it, and it shows which decision did what.

### HODL benchmarks misjudge skill (bear-market scenario)
The curator shifts the range ahead of an ~18% price drop. (`test_bearMarket_hodlBenchmarkMisjudgesSkill`)

| | Result |
|---|---|
| Vault value | 17.41 |
| HODL value | 18.20 |
| **HODL benchmark verdict** | **−0.79: "bad curator"** |
| **AlphaLedger verdict** | **+0.76: the decision added value, and the curator is paid for it** |

### Live demo (Unichain Sepolia)
`script/SeedDemo.s.sol` ran an LP deposit, trading, and five curator decisions on the deployed vault, with every deposit and decision checked against Chainlink:

| Decision | Alpha (WETH) |
|---|---|
| Concentrate around active trading | +0.253 |
| Shift the range ahead of an ETH drop | +0.053 |
| Widen far from where trading happens | −0.130 |
| Re-concentrate around the new price | +0.550 |

3 of 4 winning. Measured against the never-acted vault the curator added **+0.663 WETH**, so it is paid on that and unlocks 4× capacity. The fifth decision is left open so the app shows a live one.

## Deployment (Unichain Sepolia)

| Contract | Address |
|---|---|
| AlphaLedgerHook (hook + vault) | [`0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0`](https://sepolia.uniscan.xyz/address/0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0), source [verified on Sourcify](https://repo.sourcify.dev/1301/0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0) (exact match) |
| Uniswap v4 PoolManager | [`0x00B036B58a818B1BC34d502D3fE730Db729e62AC`](https://sepolia.uniscan.xyz/address/0x00B036B58a818B1BC34d502D3fE730Db729e62AC) |
| Chainlink ETH / USD feed | [`0xd9c93081210dFc33326B2af4C2c11848095E6a9a`](https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a) |
| Mock WETH | [`0xE1Ebe75B3B24608d84a73C545626D766CCc66de2`](https://sepolia.uniscan.xyz/address/0xE1Ebe75B3B24608d84a73C545626D766CCc66de2) |
| Mock USDC | [`0x3c038AB442205b393fe8c219E86e59F8B7E4d54a`](https://sepolia.uniscan.xyz/address/0x3c038AB442205b393fe8c219E86e59F8B7E4d54a) |
| Swap router (PoolSwapTest) | [`0x32964a207070616B6daE21513A2AcAfb223aa713`](https://sepolia.uniscan.xyz/address/0x32964a207070616B6daE21513A2AcAfb223aa713) |

## How it compares

| Approach | What's measured | Problem |
|---|---|---|
| Curated vaults (Charm, Arrakis, Gamma) | Vault share price | Fees charged with no proof of skill |
| Restricted curators (delegation caveats) | Nothing | Limits what a curator can do, not whether it helps |
| HODL-benchmark scoring | Vault vs. holding, per epoch | Measures market direction; punishes good curators in downturns |
| Passive-twin scoring | Vault vs. a passive full-range position | Rewards concentration itself, so idle or harmful curators still get paid |
| **AlphaLedger** | **Each decision vs. not making it, and the vault vs. its never-acted self** | — |

## Frontend

`frontend/` (Vite + React + viem), live at [alphaledger-topaz.vercel.app](https://alphaledger-topaz.vercel.app), has four pages and a slide deck (`#/deck`, arrow keys to move):

- **Story:** how AlphaLedger works, in four steps.
- **Evidence:** every result above, with the tests behind it.
- **Explorer:** replay the real Unichain week under any curator style, watching the price, the curator's range and each decision's alpha. The numbers are exported from the hook's own Solidity (`EXPORT_REPLAY=true forge test --match-contract ReplayTest`), not re-implemented in JavaScript.
- **App:** the live vault. Connect a wallet, get test tokens, deposit, trade against the pool, and (as curator) rebalance. The decision ledger is read from on-chain events.

```bash
cd frontend && npm install && npm run dev
```

The App page uses `deployments/1301.json` (Unichain Sepolia) when present, and `deployments/31337.json` (local anvil) in development.

## Security

Covered by tests in `test/Attacks.t.sol` and `test/AlphaLedgerHook.t.sol`:
- Hook callbacks and `unlockCallback` only accept the PoolManager.
- The curator can rebalance but **cannot withdraw LP funds**.
- **Sandwich guard:** deposits, withdrawals and rebalances are refused if the price has moved more than ~2% (200 ticks) within the current block, so an attacker can't push the price to distort a settlement or mint cheap shares.
- **Chainlink price check:** deposits and rebalances are refused if the pool tick is more than ~6% (600 ticks) from the Chainlink ETH/USD price, or if the feed is older than 25 hours. The same-block guard can't see a price pushed over several blocks; this can. Withdrawals never depend on the oracle, so a stale feed can't lock LP funds.
- **Reentrancy guard** (transient storage) on deposit, withdraw and rebalance: a token with transfer callbacks can't re-enter the vault. Token transfers use `SafeTransferLib`.
- Vault inflation via donation can't steal a later depositor's funds (dead shares + value-based share pricing).
- **No fee farming:** same-range "decisions" are rejected, and settlements triggered by LP deposits/withdrawals are measured but never credited to the curator or used to charge a fee.
- Performance fee is capped at 30% and only charged on value added above the high-water mark.

## Limitations

- The shadow is marked along the *real* price path. Had the curator's liquidity stayed in the old range, prices and fee shares would differ slightly (a first-order approximation).
- Settlement and share pricing use the pool price, kept within ~6% of Chainlink. A manipulation inside that band is still possible; a tighter band would also block honest trading on a thin testnet pool.
- Short decisions are noisy, which is why capacity requires a minimum track record.
- A decision's alpha covers its own window, which ends at the next liquidity event (rebalance, deposit or withdrawal). Later effects of a move (for example, inventory it accumulated) show up in value added, not in that decision's alpha.
- Fees are crystallised when paid: a curator who is ahead, gets paid, then falls behind keeps that fee (standard high-water-mark behaviour). A vesting or clawback period would close this.
- The vault never swaps. When the price leaves the range the vault ends up holding one token, and recentering can only deploy what it holds. Value added captures the cost of this, but a production curator would also need a swap-to-rebalance action.
- In the replay, prices move to the real path by arbitrage, so fees are what that path would pay this vault. Real pools also see uninformed flow, which would add fees to every curator equally.
- One hook instance manages one pool and one curator.

## Project structure

```
src/
  AlphaLedgerHook.sol      hook + vault: deposits, decisions, shadow tracking, fees, reputation
  libraries/AlphaMath.sol  position amounts, valuation, shadow fee per swap
  interfaces/IChainlinkFeed.sol  the Chainlink feed functions the hook reads
backtest/
  fetch_swaps.py           downloads real swaps from the Unichain v4 ETH/USDC pool
  prepare_path.py          turns them into the price path the replay reads
  data/                    the downloaded swaps and the packed path
frontend/                  story, evidence, replay explorer and live vault app
script/
  Deploy.s.sol             deploys mock WETH/USDC, mines the hook address, creates the pool at the Chainlink price
  SeedDemo.s.sol           replays the demo story
test/
  AlphaMath.t.sol          unit + fuzz tests for the math
  AlphaLedgerHook.t.sol    integration tests against the real PoolManager
  Scenarios.t.sol          bear-market and passive-curator scenarios
  Benchmarks.t.sol         AlphaLedger vs HODL and full-range benchmarks
  Replay.t.sol             a real week of Unichain ETH/USDC prices, four curator styles
  Fuzz.t.sol               fuzzed measurement accuracy and round trips
  Invariants.t.sol         random LPs, traders and curator moves; accounting invariants
  Attacks.t.sol            adversarial tests
  Oracle.t.sol             Chainlink price check: conversion, manipulation, stale feed
  EdgeCases.t.sol          unbound pool, dust, full exit and re-entry, bad ranges, unused callbacks
```

## Run it

Requires [Foundry](https://book.getfoundry.sh/).

```bash
git clone --recurse-submodules https://github.com/Feyisara2108/alphaledger
cd alphaledger
forge test
```

Scenario output:

```bash
forge test --match-contract 'ScenariosTest|BenchmarksTest' -vv
```

Local demo chain:

```bash
anvil --code-size-limit 50000
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
forge script script/SeedDemo.s.sol --rpc-url http://127.0.0.1:8545 --broadcast --skip-simulation --slow
```

Unichain Sepolia (uses the official v4 PoolManager):

```bash
cp .env.example .env   # add PRIVATE_KEY (and optionally CURATOR_PRIVATE_KEY); ORACLE is the Chainlink ETH/USD feed
source .env
forge script script/Deploy.s.sol --rpc-url unichain_sepolia --broadcast --slow
forge script script/SeedDemo.s.sol --rpc-url unichain_sepolia --broadcast --skip-simulation --slow
```

`--skip-simulation` is needed because the sandwich guard refuses vault actions after large price moves in the same block, and forge's simulation runs every transaction in one block.

**Tests:** 92 passing (unit, fuzz, invariant, integration, scenario, benchmark, attack, oracle, edge-case, real-data replay) · 98% line and 100% function coverage on the hook, 100% on `AlphaMath`.

## Partner integrations

**Chainlink Data Feeds** (ETH / USD on Unichain Sepolia, `0xd9c93081210dFc33326B2af4C2c11848095E6a9a`):
- [`src/AlphaLedgerHook.sol`](src/AlphaLedgerHook.sol): `oracleTick()` converts the feed's answer into a pool tick; `_checkOracle()` refuses deposits and curator rebalances when the pool is too far from it or the feed is stale.
- [`src/interfaces/IChainlinkFeed.sol`](src/interfaces/IChainlinkFeed.sol): the `AggregatorV3Interface` functions the hook reads.
- [`script/Deploy.s.sol`](script/Deploy.s.sol): reads the feed to start the pool at the live ETH price and passes it to the hook.
- [`test/Oracle.t.sol`](test/Oracle.t.sol): price conversion in both token orders, multi-block manipulation, stale feed, and withdrawals that still work when the oracle doesn't.

**Unichain:** deployed on Unichain Sepolia against the official v4 PoolManager, and the evidence replays real swaps from Unichain mainnet's ETH/USDC v4 pool.

## Credits

- [Uniswap v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery): `SqrtPriceMath`, `FullMath`, `TickMath`, `LiquidityAmounts`, hook interfaces and test utilities.
- [forge-std](https://github.com/foundry-rs/forge-std) and [solmate](https://github.com/transmissions11/solmate): testing framework, mock tokens, `SafeTransferLib` and `FixedPointMathLib.sqrt`.
- [Chainlink](https://docs.chain.link/data-feeds/api-reference): `AggregatorV3Interface` (the subset in `IChainlinkFeed.sol`).

## License

MIT
