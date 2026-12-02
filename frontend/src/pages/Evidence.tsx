import { useEffect, useState } from "react";
import { STYLES, loadAllRuns, loadMeta } from "../lib/replay";
import type { Meta, Run, Style } from "../lib/replay";
import { dateTime, pct, signClass, usd } from "../lib/format";

const REPO = "https://github.com/Feyisara2108/alphaledger/blob/main";

const SCENARIOS = [
  { what: "Curator widens the range away from trading", hodl: "+0.21", full: "+0.19", ours: "−0.40", truth: "The decision lost money" },
  { what: "Curator does nothing in a quiet market", hodl: "+0.61", full: "+0.59", ours: "0", truth: "No skill was used" },
  { what: "A good move (+0.34), then a bad one (−0.47)", hodl: "—", full: "+0.50", ours: "+0.34 / −0.47", truth: "One helped, one hurt" },
];

const SECURITY = [
  ["Only the PoolManager", "Hook callbacks and unlockCallback reject every other caller."],
  ["Curator can't take funds", "The curator can move liquidity but can't withdraw LP money."],
  ["Sandwich guard", "Vault actions are refused after a >2% price move inside the same block. The largest real one-block move in the replayed week was 0.8%."],
  ["Chainlink price check", "Deposits and curator moves are refused if the pool is more than ~6% from the Chainlink ETH/USD price, or if the feed is stale. This catches manipulation held over several blocks. Withdrawals never depend on the oracle."],
  ["Reentrancy guard", "Transient-storage lock on deposit, withdraw and rebalance, tested with a malicious callback token."],
  ["Inflation attack", "Dead shares and value-based pricing keep a later depositor's funds safe from donation tricks."],
  ["No fee farming", "Same-range moves are rejected; LP deposits and withdrawals never trigger a fee."],
];

const LIMITS = [
  "Shadows are marked along the real price path. With the curator's liquidity elsewhere, prices and fee shares would differ slightly.",
  "Settlement uses the pool price, checked against Chainlink within ~6%. A manipulation smaller than that band is still possible; a tighter band would also block honest trading on a thin testnet pool.",
  "Fees are crystallised when paid. A curator who is ahead, gets paid, then falls behind keeps that fee, as with any high-water mark.",
  "The vault never swaps, so after the price leaves the range it holds one token. Value added captures this cost.",
  "In the replay, prices follow the real path through arbitrage. Real pools also see uninformed flow, which adds fees for every curator equally.",
];

export function Evidence() {
  const [runs, setRuns] = useState<Record<Style, Run> | null>(null);
  const [meta, setMeta] = useState<Meta | null>(null);
  useEffect(() => {
    loadAllRuns().then(setRuns).catch(() => setRuns(null));
    loadMeta().then(setMeta).catch(() => setMeta(null));
  }, []);

  return (
    <>
      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">Evidence</span>
            <h1 className="h-section">Every claim has a test behind it.</h1>
            <p className="lede">Unit, fuzz, invariant, attack, benchmark and real-data tests, all against the real Uniswap v4 PoolManager.</p>
          </div>
          <div className="grid-4">
            <div className="card">
              <span className="stat-value">69</span>
              <span className="stat-label">tests passing</span>
            </div>
            <div className="card">
              <span className="stat-value">91.5%</span>
              <span className="stat-label">line coverage of the hook</span>
            </div>
            <div className="card">
              <span className="stat-value">84,576</span>
              <span className="stat-label">real Unichain swaps replayed</span>
            </div>
            <div className="card">
              <span className="stat-value">~10 wei</span>
              <span className="stat-label">shadow error on a 20-token vault</span>
            </div>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">01 · Real data</span>
            <h2 className="h-section">A week of Unichain ETH/USDC.</h2>
            <p className="lede">
              {meta
                ? `${meta.pool}, ${dateTime(meta.fromTime)} to ${dateTime(meta.toTime)} UTC. ETH moved from ${usd(meta.startPrice)} to about $1,643.`
                : "One week of the Unichain ETH/USDC v4 pool."}{" "}
              The vault follows the exact price path (42,235 block-level moves) under four curator styles.
            </p>
          </div>
          <div className="book">
            <div className="table-scroll">
              <table className="ledger">
                <thead>
                  <tr>
                    <th>Curator</th>
                    <th className="num">Decisions (wins)</th>
                    <th className="num">vs HODL</th>
                    <th className="num">vs full-range</th>
                    <th className="num">Value added</th>
                    <th className="num">Paid</th>
                  </tr>
                </thead>
                <tbody>
                  {STYLES.map((s) => {
                    const f = runs?.[s.id]?.final;
                    return (
                      <tr key={s.id}>
                        <td className="desc">
                          <strong>{s.name}</strong>
                          <div className="muted" style={{ fontSize: 13 }}>
                            {s.blurb}
                          </div>
                        </td>
                        <td className="num">{f ? `${f.decisions} (${f.wins})` : "…"}</td>
                        <td className={`num ${f ? signClass(f.vault - f.hodl) : ""}`}>{f ? pct((f.vault - f.hodl) / f.hodl) : "…"}</td>
                        <td className={`num ${f ? signClass(f.vault - f.twin) : ""}`}>{f ? pct((f.vault - f.twin) / f.twin) : "…"}</td>
                        <td className={`num ${f ? signClass(f.valueAdded / f.vault, 5e-6) : ""}`} style={{ fontWeight: 700 }}>
                          {f ? pct(f.valueAdded / f.vault) : "…"}
                        </td>
                        <td className="num">{f ? (f.feePpm > 0 ? `${(f.feePpm / 10_000).toFixed(2)}%` : "no") : "…"}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
          <div className="grid-3" style={{ marginTop: 16 }}>
            <div className="card verdict">
              <strong>HODL blames the idle vault</strong>
              <p className="muted">It reports −0.66% for a curator who never acted. AlphaLedger reports exactly 0.</p>
            </div>
            <div className="card verdict loss">
              <strong>The loss is split</strong>
              <p className="muted">Recenter's −1.82% = −0.66% from the market and starting range, plus −1.18% from the curator's decisions.</p>
            </div>
            <div className="card verdict gain">
              <strong>Explanation and pay, separated</strong>
              <p className="muted">Recenter's decisions summed to +0.36% one at a time but lost 1.18% overall. Pay follows the total, so it earns nothing.</p>
            </div>
          </div>
          <p style={{ marginTop: 20 }}>
            <a className="link-arrow" href="#/explorer">
              Replay it in the explorer →
            </a>
          </p>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">02 · Benchmarks vs. AlphaLedger</span>
            <h2 className="h-section">Benchmarks pay for concentration, not choices.</h2>
            <p className="lede">Same vault (20 tokens), same price path, three ways to grade it. From test/Benchmarks.t.sol.</p>
          </div>
          <div className="book">
            <div className="table-scroll">
              <table className="ledger">
                <thead>
                  <tr>
                    <th>Scenario</th>
                    <th className="num">vs HODL</th>
                    <th className="num">vs full-range</th>
                    <th className="num">AlphaLedger</th>
                    <th>Truth</th>
                  </tr>
                </thead>
                <tbody>
                  {SCENARIOS.map((s) => (
                    <tr key={s.what}>
                      <td className="desc">{s.what}</td>
                      <td className="num">{s.hodl}</td>
                      <td className="num">{s.full}</td>
                      <td className="num" style={{ fontWeight: 700 }}>
                        {s.ours}
                      </td>
                      <td className="desc muted">{s.truth}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
          <div className="grid-2" style={{ marginTop: 16 }}>
            <div className="card verdict gain">
              <strong>Bear market: HODL says "bad curator"</strong>
              <p className="muted">
                The curator shifts the range ahead of an 18% drop. Vault 17.41 vs HODL 18.20, so HODL scores −0.79. AlphaLedger scores the move
                +0.76 and pays for it.
              </p>
            </div>
            <div className="card verdict">
              <strong>Hold is measured as nothing</strong>
              <p className="muted">
                Keeping the same range gives about 10 wei of alpha on a 20-token vault, and fuzzing keeps the error under one part per billion.
              </p>
            </div>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap grid-2" style={{ alignItems: "start", gap: 40 }}>
          <div>
            <div className="section-head">
              <span className="eyebrow">03 · Security</span>
              <h2 className="h-section">Built to be attacked.</h2>
            </div>
            <div className="book">
              <table className="ledger">
                <tbody>
                  {SECURITY.map(([t, d]) => (
                    <tr key={t}>
                      <td className="desc" style={{ width: "36%" }}>
                        <strong>{t}</strong>
                      </td>
                      <td className="desc muted">{d}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
          <div>
            <div className="section-head">
              <span className="eyebrow">04 · Limitations</span>
              <h2 className="h-section">What it doesn't do yet.</h2>
            </div>
            <ul style={{ margin: 0, paddingLeft: 20, display: "grid", gap: 12, color: "var(--ink-soft)" }}>
              {LIMITS.map((l) => (
                <li key={l}>{l}</li>
              ))}
            </ul>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">Run it yourself</span>
            <h2 className="h-section">Three commands.</h2>
          </div>
          <div className="code">{`git clone --recurse-submodules https://github.com/Feyisara2108/alphaledger
cd alphaledger
forge test                                   # all 69 tests
forge test --match-contract ReplayTest -vv   # the real week`}</div>
          <p style={{ marginTop: 20 }}>
            <a className="link-arrow" href={`${REPO}/src/AlphaLedgerHook.sol`} target="_blank" rel="noreferrer">
              Read the hook →
            </a>
          </p>
        </div>
      </section>
    </>
  );
}
