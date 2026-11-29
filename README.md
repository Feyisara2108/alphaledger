# AlphaLedger

**Proof-of-Skill for Curated Liquidity on Uniswap v4**

> UHI11 Hookathon · Theme: Active Management and Curated Liquidity · 🚧 Work in progress

## The problem

Most active LP management underperforms simply holding, yet curators charge fees regardless, and LPs can't tell whether their curator's decisions helped or hurt. Benchmarking against HODL doesn't fix this: it measures the market's direction, not the curator's skill.

## The idea

AlphaLedger is a Uniswap v4 hook that measures the value of **every curator decision** on-chain. When a curator rebalances, the hook keeps a zero-capital *shadow* of the abandoned position and marks it along the real price path. When the decision settles, its **alpha** (real position minus shadow, valued at the same price) is recorded in an on-chain ledger. Curators are paid only on proven positive alpha, and their alpha record caps how much capital they can manage.

## Status

| Component | Status |
|---|---|
| `AlphaMath`: position amounts & valuation | ✅ Done, unit + fuzz tested |
| Shadow fee accrual | ✅ Done, unit + fuzz tested |
| `AlphaLedgerHook`: vault, decisions, shadow tracking | ✅ Core done, integration tested |
| Performance fee & reputation | ⏳ Planned |
| Backtest on real swap data | ⏳ Planned |

## Build & test

Requires [Foundry](https://book.getfoundry.sh/).

```bash
git clone --recurse-submodules <repo-url>
cd alphaledger
forge build
forge test
```

## Partner integrations

No partner integrations yet.

## Credits

- [Uniswap v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery): `SqrtPriceMath`, `FullMath`, `TickMath` and hook interfaces.
- [forge-std](https://github.com/foundry-rs/forge-std): testing framework.

## License

MIT
