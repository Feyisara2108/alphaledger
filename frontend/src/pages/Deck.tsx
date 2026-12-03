import { useCallback, useEffect, useState } from "react";
import type { ReactNode } from "react";
import { Logo } from "../components/Logo";
import {
  ArchitectureDiagram,
  PayDiagram,
  ShadowDiagram,
  WeekBars,
} from "../components/DeckDiagrams";

const HOOK = "0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0";
const SCAN = "https://sepolia.uniscan.xyz/address/";

interface Slide {
  label: string;
  body: ReactNode;
}

const SLIDES: Slide[] = [
  {
    label: "AlphaLedger",
    body: (
      <div className="slide-title">
        <div className="row" style={{ gap: 14 }}>
          <Logo size={44} />
          <span className="slide-brand">AlphaLedger</span>
        </div>
        <h1>
          Pay curators for the <span className="accent">decisions</span> that
          work.
        </h1>
        <p className="slide-lede">
          A Uniswap v4 hook that scores every curator move on-chain against not
          making it, and pays only for value added.
        </p>
        <p className="muted">
          Feyisara · UHI11 Hookathon · Active Management &amp; Curated Liquidity
        </p>
      </div>
    ),
  },
  {
    label: "The problem",
    body: (
      <>
        <h2>Curators get paid whether their moves help or not.</h2>
        <div className="slide-grid-3">
          <div className="slide-card">
            <b>Fees on luck</b>
            <p>Vault managers take a cut of returns the market produced.</p>
          </div>
          <div className="slide-card">
            <b>Benchmarks grade the market</b>
            <p>
              HODL or passive-LP benchmarks blame a good curator in a falling
              market and reward an idle one in a quiet market.
            </p>
          </div>
          <div className="slide-card">
            <b>No decision-level record</b>
            <p>
              LPs can't see which moves helped and which hurt, so capital can't
              follow skill.
            </p>
          </div>
        </div>
      </>
    ),
  },
  {
    label: "The idea",
    body: (
      <div className="slide-split">
        <div className="slide-text">
          <h2>Every move leaves a shadow.</h2>
          <p className="slide-lede">
            When the curator moves the vault's liquidity, the hook keeps a
            zero-capital shadow: the range it just left, funded with the same
            holdings. On every swap the shadow earns the fee it would have
            earned. At the next move, vault and shadow are valued at the same
            price.
          </p>
          <div className="code slide-code">{`alpha = value(vault) − value(shadow)`}</div>
          <p className="muted">
            Each decision gets its own line in an on-chain ledger. No external
            benchmark.
          </p>
        </div>
        <ShadowDiagram />
      </div>
    ),
  },
  {
    label: "How the hook works",
    body: (
      <>
        <h2>A normal pool for traders. A ledger for LPs.</h2>
        <ArchitectureDiagram />
        <p className="muted">
          Hook permissions: beforeInitialize, before Add/Remove Liquidity,
          beforeSwap, afterSwap. No dynamic fees, no custom curve, no swap
          deltas, so the pool routes like any v4 pool. Only the hook can move
          liquidity, so no decision can skip the ledger.
        </p>
      </>
    ),
  },
  {
    label: "How curators are paid",
    body: (
      <div className="slide-split">
        <div className="slide-text">
          <h2>Pay follows value added, never the market.</h2>
          <ul className="slide-list">
            <li>
              <b>Never-acted vault.</b> A second shadow tracks the vault as if
              the curator had never moved.
            </li>
            <li>
              <b>High-water mark.</b> 20% of value added above the previous
              peak, paid in new shares.
            </li>
            <li>
              <b>Capacity follows skill.</b> 3+ decisions and positive value
              added: 2× capacity at 50% wins, 4× at 70%.
            </li>
          </ul>
        </div>
        <PayDiagram />
      </div>
    ),
  },
  {
    label: "Evidence: a real week",
    body: (
      <>
        <h2>
          Benchmarks blamed every curator. AlphaLedger found the curator's
          share.
        </h2>
        <p className="muted">
          84,576 real swaps from Unichain's ETH/USDC v4 pool (Nov 23–30),
          replayed through the hook. ETH fell ~6%.
        </p>
        <WeekBars />
        <p className="muted">
          A curator who never acts adds 0: the loss is the market's. Only the
          curator's own share is ever paid or blamed.
        </p>
      </>
    ),
  },
  {
    label: "Live on Unichain Sepolia",
    body: (
      <>
        <h2>Live on Unichain Sepolia, checked by Chainlink.</h2>
        <div className="slide-grid-4">
          <div className="slide-stat">
            <span>4</span>
            <small>curator decisions settled</small>
          </div>
          <div className="slide-stat">
            <span>3/4</span>
            <small>helped</small>
          </div>
          <div className="slide-stat">
            <span className="gain">+0.663</span>
            <small>WETH value added</small>
          </div>
          <div className="slide-stat">
            <span>4×</span>
            <small>capacity unlocked</small>
          </div>
        </div>
        <p className="slide-lede">
          Every deposit and curator move is checked against Chainlink's ETH/USD
          feed: refused if the pool is more than ~6% off or the feed is stale.
          Withdrawals never depend on the oracle.
        </p>
        <p className="mono muted" style={{ fontSize: 14 }}>
          hook{" "}
          <a href={SCAN + HOOK} target="_blank" rel="noreferrer">
            {HOOK}
          </a>
        </p>
      </>
    ),
  },
  {
    label: "Built to be trusted",
    body: (
      <>
        <h2>92 tests. 98% of the hook covered.</h2>
        <div className="slide-grid-3">
          <div className="slide-card">
            <b>Attacks</b>
            <p>
              Sandwich and multi-block manipulation, reentrancy, donation
              inflation, fee farming, outside liquidity.
            </p>
          </div>
          <div className="slide-card">
            <b>Properties</b>
            <p>
              Fuzzed accuracy (an untouched shadow matches the vault to ~10 wei)
              and invariants over random LPs, traders and curators.
            </p>
          </div>
          <div className="slide-card">
            <b>Real data</b>
            <p>
              A week of Unichain swaps replayed through the hook's own Solidity
              in Foundry, four curator styles.
            </p>
          </div>
        </div>
      </>
    ),
  },
  {
    label: "Why it's different",
    body: (
      <>
        <h2>Graded per decision, against the curator's own alternative.</h2>
        <table className="ledger slide-table">
          <thead>
            <tr>
              <th>Approach</th>
              <th>Measures against</th>
              <th>Blind spot</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td className="desc">HODL benchmark</td>
              <td className="desc">holding the tokens</td>
              <td className="desc">market direction</td>
            </tr>
            <tr>
              <td className="desc">Passive full-range twin</td>
              <td className="desc">a fixed passive LP</td>
              <td className="desc">range width, whole-period only</td>
            </tr>
            <tr>
              <td className="desc">
                <b>AlphaLedger</b>
              </td>
              <td className="desc">
                <b>the move not made, and the vault never acted</b>
              </td>
              <td className="desc">
                <b>each decision scored on its own</b>
              </td>
            </tr>
          </tbody>
        </table>
      </>
    ),
  },
  {
    label: "Try it",
    body: (
      <div className="slide-title">
        <h2>Pay curators for the decisions that work.</h2>
        <div className="slide-links">
          <a className="btn" href="#/explorer">
            Replay the real week →
          </a>
          <a className="btn ghost" href="#/app">
            Use the live vault
          </a>
          <a
            className="btn ghost"
            href="https://github.com/Feyisara2108/alphaledger"
            target="_blank"
            rel="noreferrer"
          >
            Source on GitHub
          </a>
        </div>
        <p className="muted">
          Partner integration: Chainlink Data Feeds · Deployed on Unichain
          Sepolia
        </p>
      </div>
    ),
  },
];

export function Deck() {
  const [i, setI] = useState(() => {
    const m = window.location.hash.match(/deck\/(\d+)/);
    return m ? Math.min(SLIDES.length - 1, Math.max(0, Number(m[1]) - 1)) : 0;
  });
  const go = useCallback(
    (n: number) => setI(Math.min(SLIDES.length - 1, Math.max(0, n))),
    [],
  );

  useEffect(() => {
    window.history.replaceState(null, "", `#/deck/${i + 1}`);
  }, [i]);

  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      if (e.key === "ArrowRight" || e.key === " " || e.key === "PageDown")
        go(i + 1);
      if (e.key === "ArrowLeft" || e.key === "PageUp") go(i - 1);
      if (e.key === "Home") go(0);
      if (e.key === "End") go(SLIDES.length - 1);
    };
    window.addEventListener("keydown", on);
    return () => window.removeEventListener("keydown", on);
  }, [i, go]);

  const s = SLIDES[i];
  return (
    <div className="deck">
      <div className="deck-top">
        <a href="#/" className="wordmark">
          <Logo size={24} />
          <span>AlphaLedger</span>
        </a>
        <span className="muted">{s.label}</span>
      </div>
      <div className="deck-slide" key={i}>
        {s.body}
      </div>
      <div className="deck-bar">
        <button
          className="btn ghost small"
          onClick={() => go(i - 1)}
          disabled={i === 0}
          aria-label="Previous slide"
        >
          ←
        </button>
        <div className="deck-progress">
          {SLIDES.map((_, k) => (
            <button
              key={k}
              className={k === i ? "on" : ""}
              onClick={() => go(k)}
              aria-label={`Slide ${k + 1}`}
            />
          ))}
        </div>
        <span className="mono muted" style={{ fontSize: 13 }}>
          {i + 1} / {SLIDES.length}
        </span>
        <button
          className="btn small"
          onClick={() => go(i + 1)}
          disabled={i === SLIDES.length - 1}
          aria-label="Next slide"
        >
          →
        </button>
      </div>
    </div>
  );
}
