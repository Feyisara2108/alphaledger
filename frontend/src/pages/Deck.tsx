import { useCallback, useEffect, useState } from "react";
import type { ReactNode } from "react";
import { Logo } from "../components/Logo";
import { ArchitectureDiagram, PayDiagram, ShadowDiagram, WeekBars } from "../components/DeckDiagrams";

const HOOK = "0x2ae610528e3A427734Ab65fA95AfF340E44D6AC0";
const SCAN = "https://sepolia.uniscan.xyz/address/";
const SITE = "alphaledger-topaz.vercel.app";
const REPO = "github.com/Feyisara2108/alphaledger";

interface Slide {
  section: string;
  source?: string;
  dark?: boolean;
  body: ReactNode;
}

const SLIDES: Slide[] = [
  {
    section: "Uniswap v4 hook · UHI11 · Active Management and Curated Liquidity",
    dark: true,
    body: (
      <div className="s-center">
        <div className="s-brand">
          <Logo size={56} />
          <span>AlphaLedger</span>
        </div>
        <h1 className="s-hero">
          Pay curators for the <span className="s-accent">decisions</span> that work.
        </h1>
        <p className="s-lede">Every curator move is scored on-chain against not making it. Curators are paid only for value they add.</p>
        <p className="s-mono s-dim">
          {REPO} · {SITE}
        </p>
      </div>
    ),
  },
  {
    section: "The problem",
    body: (
      <>
        <h2>Curators get paid whether their moves help or not.</h2>
        <div className="s-two">
          <div className="s-card s-card-loss">
            <span className="s-tag s-loss">Today</span>
            <p>
              A curator rebalances LP capital and takes a cut, good result or bad. Benchmarks like HODL or a passive LP grade the market: a good
              curator looks bad in a downturn, an idle one looks great in a quiet week.
            </p>
          </div>
          <div className="s-card s-card-brand">
            <span className="s-tag s-brandc">What LPs need</span>
            <p>
              A record of each decision: which moves helped, which hurt, measured on-chain. Pay only for value the curator added, so capital
              can follow skill instead of luck.
            </p>
          </div>
        </div>
      </>
    ),
  },
  {
    section: "The idea",
    body: (
      <div className="s-split">
        <div className="s-stack">
          <h2>Every move leaves a shadow.</h2>
          <p>
            When the curator moves the liquidity, the hook keeps a zero-capital shadow of the range it left, funded with the same holdings.
            Every swap credits the shadow the fee it would have earned.
          </p>
          <div className="s-formula">alpha = value(vault) − value(shadow)</div>
          <p className="s-dim">At the next move both are valued at the same price. That decision's alpha goes on-chain, forever.</p>
        </div>
        <ShadowDiagram />
      </div>
    ),
  },
  {
    section: "How it works",
    source: "src/AlphaLedgerHook.sol",
    body: (
      <>
        <h2>A normal pool for traders. A ledger for LPs.</h2>
        <ArchitectureDiagram />
        <p className="s-dim">
          No dynamic fees, no custom curve, no swap deltas: it routes like any v4 pool. Only the hook can move liquidity, so no decision skips
          the ledger.
        </p>
      </>
    ),
  },
  {
    section: "How curators are paid",
    body: (
      <div className="s-split">
        <div className="s-stack">
          <h2>Pay follows value added, never the market.</h2>
          <ul className="s-list">
            <li>
              <b>Never-acted vault:</b> a second shadow is the vault as if the curator had never moved.
            </li>
            <li>
              <b>High-water mark:</b> 20% of value added above the last peak, paid in new shares.
            </li>
            <li>
              <b>Capacity:</b> a proven record unlocks 2× capital at 50% wins, 4× at 70%.
            </li>
          </ul>
        </div>
        <PayDiagram />
      </div>
    ),
  },
  {
    section: "Evidence · a real week",
    source: "84,576 swaps, Unichain ETH/USDC v4, Nov 23–30 · test/Replay.t.sol",
    body: (
      <>
        <h2>Benchmarks blamed every curator. AlphaLedger found the curator's share.</h2>
        <WeekBars />
      </>
    ),
  },
  {
    section: "The result in one line",
    source: "Hyperactive curator, 175 decisions, real Unichain week",
    dark: true,
    body: (
      <div className="s-center">
        <div className="s-big">
          <span className="s-dim-num">−2.51%</span>
          <span className="s-arrow">→</span>
          <span className="s-accent">−0.62%</span>
        </div>
        <p className="s-lede">
          HODL blamed this curator for the whole market drop. AlphaLedger measured the curator's own share, and pays or blames only that.
        </p>
      </div>
    ),
  },
  {
    section: "Live on Unichain Sepolia",
    source: `hook ${HOOK.slice(0, 6)}…${HOOK.slice(-4)} · checked by Chainlink ETH/USD`,
    body: (
      <div className="s-split s-split-wide">
        <div className="s-stack">
          <h2>Live, with a real on-chain ledger.</h2>
          <div className="s-stats">
            <div>
              <b>3 / 4</b>
              <span>curator decisions helped</span>
            </div>
            <div>
              <b className="s-gain">+0.663</b>
              <span>WETH value added, paid</span>
            </div>
            <div>
              <b>4×</b>
              <span>capacity unlocked</span>
            </div>
          </div>
          <p className="s-dim">
            Every deposit and curator move is checked against Chainlink: refused if the pool is ~6% off or the feed is stale. Withdrawals never
            depend on it.
          </p>
        </div>
        <a href={SCAN + HOOK} target="_blank" rel="noreferrer" className="s-shot">
          <img src="deck/app.jpg" alt="The live AlphaLedger vault on Unichain Sepolia with its decision ledger" />
        </a>
      </div>
    ),
  },
  {
    section: "Built to be trusted",
    source: "forge test · forge coverage",
    body: (
      <>
        <h2>Tested like it holds real money.</h2>
        <div className="s-stats s-stats-4">
          <div>
            <b>92</b>
            <span>tests passing</span>
          </div>
          <div>
            <b>98%</b>
            <span>hook lines covered</span>
          </div>
          <div>
            <b>~10 wei</b>
            <span>shadow error, untouched vault</span>
          </div>
          <div>
            <b>84,576</b>
            <span>real swaps replayed</span>
          </div>
        </div>
        <p className="s-dim">
          Fuzz and invariant tests, sandwich and multi-block manipulation, reentrancy, donation inflation, fee farming, stale oracle.
        </p>
      </>
    ),
  },
  {
    section: "Why it's different",
    body: (
      <>
        <h2>Graded per decision, against the curator's own alternative.</h2>
        <table className="ledger s-table">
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
              <td className="desc">range width; whole period only</td>
            </tr>
            <tr className="s-row-us">
              <td className="desc">AlphaLedger</td>
              <td className="desc">the move not made, and the never-acted vault</td>
              <td className="desc">each decision scored on its own</td>
            </tr>
          </tbody>
        </table>
      </>
    ),
  },
  {
    section: "Try it",
    dark: true,
    body: (
      <div className="s-center">
        <h2>Pay curators for the decisions that work.</h2>
        <div className="s-links">
          <span>
            <b>App</b> {SITE}
          </span>
          <span>
            <b>Code</b> {REPO}
          </span>
          <span>
            <b>Partner</b> Chainlink Data Feeds · deployed on Unichain
          </span>
        </div>
        <p className="s-dim">Built by Feyisara for the UHI11 Hookathon.</p>
      </div>
    ),
  },
];

export function Deck() {
  const [i, setI] = useState(() => {
    const m = window.location.hash.match(/deck\/(\d+)/);
    return m ? Math.min(SLIDES.length - 1, Math.max(0, Number(m[1]) - 1)) : 0;
  });
  const go = useCallback((n: number) => setI(Math.min(SLIDES.length - 1, Math.max(0, n))), []);

  useEffect(() => {
    window.history.replaceState(null, "", `#/deck/${i + 1}`);
  }, [i]);

  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      if (e.key === "ArrowRight" || e.key === " " || e.key === "PageDown") go(i + 1);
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
      <div className={`frame${s.dark ? " frame-dark" : ""}`} key={i}>
        <div className="s-section">{s.section}</div>
        <div className="s-body">{s.body}</div>
        <div className="s-foot">
          <span className="s-foot-brand">
            <Logo size={16} /> AlphaLedger
          </span>
          <span>{s.source ?? `${i + 1} / ${SLIDES.length}`}</span>
        </div>
      </div>
      <div className="deck-bar">
        <button className="btn ghost small" onClick={() => go(i - 1)} disabled={i === 0} aria-label="Previous slide">
          ←
        </button>
        <div className="deck-progress">
          {SLIDES.map((_, k) => (
            <button key={k} className={k === i ? "on" : ""} onClick={() => go(k)} aria-label={`Slide ${k + 1}`} />
          ))}
        </div>
        <span className="mono muted" style={{ fontSize: 13 }}>
          {i + 1} / {SLIDES.length}
        </span>
        <button className="btn small" onClick={() => go(i + 1)} disabled={i === SLIDES.length - 1} aria-label="Next slide">
          →
        </button>
      </div>
    </div>
  );
}
