import { useEffect, useState } from "react";
import { STYLES, loadAllRuns } from "../lib/replay";
import type { Run, Style } from "../lib/replay";
import { pct, signClass } from "../lib/format";
import { Identicon } from "../components/Pixel";

const DEMO = [
  { n: 1, what: "Concentrate around active trading", alpha: 0.379 },
  { n: 2, what: "Shift the range ahead of an ETH drop", alpha: 1.494 },
  { n: 3, what: "Widen far from where trading happens", alpha: -0.131 },
  { n: 4, what: "Re-concentrate around the new price", alpha: 0.264 },
];

function ShadowSketch() {
  return (
    <svg
      viewBox="0 0 320 170"
      style={{ width: "100%", maxWidth: 340, height: "auto" }}
      role="img"
      aria-label="A new range next to the shadow of the old one"
    >
      <line x1="10" x2="310" y1="150" y2="150" stroke="var(--rule-strong)" />
      <rect
        x="50"
        y="40"
        width="120"
        height="110"
        fill="none"
        stroke="var(--muted)"
        strokeDasharray="5 4"
      />
      <text
        x="56"
        y="34"
        fontSize="12"
        fill="var(--muted)"
        fontFamily="var(--mono)"
      >
        shadow: old range
      </text>
      <rect
        x="140"
        y="70"
        width="90"
        height="80"
        fill="var(--band)"
        stroke="var(--band-edge)"
      />
      <text
        x="146"
        y="64"
        fontSize="12"
        fill="var(--accent)"
        fontFamily="var(--mono)"
      >
        new range
      </text>
      <path
        d="M10 120 C60 90 90 130 140 110 S220 80 260 100 S300 120 310 105"
        fill="none"
        stroke="var(--ink)"
        strokeWidth="1.6"
      />
    </svg>
  );
}

export function Story() {
  const [runs, setRuns] = useState<Record<Style, Run> | null>(null);
  useEffect(() => {
    loadAllRuns()
      .then(setRuns)
      .catch(() => setRuns(null));
  }, []);

  return (
    <>
      <section className="hero ruled">
        <div className="wrap hero-grid">
          <div className="hero-copy">
            <span className="eyebrow">Uniswap v4 hook · curated liquidity</span>
            <h1 className="h-hero">
              Did your curator's last move make you money?{" "}
              <em>Now it's on-chain.</em>
            </h1>
            <p className="lede">
              AlphaLedger scores every rebalance a liquidity curator makes
              against not making it, and pays the curator only for value they
              actually added. No benchmark to argue about. No fees for luck.
            </p>
            <div className="cta-row">
              <a className="btn" href="#/explorer">
                Replay a real week →
              </a>
              <a className="btn ghost" href="#/app">
                Open the vault
              </a>
            </div>
            <div className="kpis">
              <div>
                <b>84,576</b>
                <span>real swaps replayed</span>
              </div>
              <div>
                <b>61</b>
                <span>tests · 91.5% lines</span>
              </div>
              <div>
                <b>~10 wei</b>
                <span>shadow error</span>
              </div>
              <div>
                <b>0</b>
                <span>fees for luck</span>
              </div>
            </div>
          </div>

          <div className="book">
            <div className="book-head">
              <span className="book-title">Just settled</span>
              <span className="muted" style={{ fontSize: 12 }}>
                WETH / USDC vault
              </span>
            </div>
            <table className="ledger">
              <tbody>
                {DEMO.map((d) => (
                  <tr key={d.n}>
                    <td className="muted">{String(d.n).padStart(2, "0")}</td>
                    <td className="desc">{d.what}</td>
                    <td className={`num ${signClass(d.alpha)}`}>
                      {d.alpha > 0 ? "+" : ""}
                      {d.alpha.toFixed(3)}
                    </td>
                    <td className="num">
                      <span className={`chip ${d.alpha > 0 ? "gain" : "loss"}`}>
                        {d.alpha > 0 ? "helped" : "hurt"}
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            <div className="book-foot">
              <span>Value added vs. never acting</span>
              <span className="gain">+0.520 WETH · paid</span>
            </div>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">The problem</span>
            <h2 className="h-section">
              Curators get paid whether their moves help or not.
            </h2>
            <p className="lede">
              Vault managers charge fees on results the market produced. Newer
              designs grade them against a benchmark, either holding the tokens
              or a passive full-range position. That grades the market and the
              range width, not the curator. In a falling market a good curator
              looks bad. In a quiet one, a curator who does nothing looks great.
            </p>
          </div>
        </div>
      </section>

      <section className="section" style={{ paddingTop: 0 }}>
        <div className="wrap">
          <div className="acts">
            <div className="act">
              <div className="act-num">01</div>
              <div className="act-body">
                <h3 className="h-card">Every move leaves a shadow.</h3>
                <p>
                  When the curator moves the vault's liquidity, the hook keeps a
                  zero-capital shadow: the range the curator just left, funded
                  with the same holdings. It is the answer to "what if you
                  hadn't moved?"
                </p>
              </div>
              <ShadowSketch />
            </div>

            <div className="act">
              <div className="act-num">02</div>
              <div className="act-body">
                <h3 className="h-card">Every swap marks the shadows.</h3>
                <p>
                  <span className="mono">beforeSwap</span> notes the price.{" "}
                  <span className="mono">afterSwap</span> credits each shadow
                  the exact fee it would have earned along the swap's real price
                  path. When nothing changes, shadow and vault agree to about 10
                  wei on a 20-token vault.
                </p>
              </div>
              <div className="code">{`beforeSwap  tstore(price)
afterSwap   shadow.fee += fee(path)
            never.fee  += fee(path)`}</div>
            </div>

            <div className="act">
              <div className="act-num">03</div>
              <div className="act-body">
                <h3 className="h-card">
                  Each decision gets a line in the ledger.
                </h3>
                <p>
                  At the next move the decision settles: the vault and its
                  shadow are valued at the same price, fees included. The
                  difference is that decision's alpha, recorded on-chain
                  forever. LPs see which moves helped and which hurt.
                </p>
              </div>
              <div className="code">{`alpha = value(vault) − value(shadow)

  #2  shift ahead of the drop   +1.494
  #3  widen away from trading   −0.131`}</div>
            </div>

            <div className="act">
              <div className="act-num">04</div>
              <div className="act-body">
                <h3 className="h-card">
                  Pay follows value added, never the market.
                </h3>
                <p>
                  A second shadow tracks the vault as if the curator had never
                  acted. The curator earns a share of the difference, above a
                  high-water mark, paid in new shares. A proven, profitable
                  record unlocks more capacity, so capital follows skill.
                </p>
              </div>
              <div className="code">{`added    = vault − never-acted
fee      = 20% × (added − peak)
capacity = 2× or 4× when proven`}</div>
            </div>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">Measured on a real week</span>
            <h2 className="h-section">
              Benchmarks blamed every curator. AlphaLedger found the curator's
              share.
            </h2>
            <p className="lede">
              84,576 real swaps from the Unichain ETH/USDC pool, replayed
              through the hook with four curator styles. ETH fell about 6%.
            </p>
          </div>
          <div className="book">
            <div className="table-scroll">
              <table className="ledger">
                <thead>
                  <tr>
                    <th>Curator</th>
                    <th className="num">Decisions</th>
                    <th className="num">HODL says</th>
                    <th className="num">AlphaLedger value added</th>
                    <th className="num">Paid</th>
                  </tr>
                </thead>
                <tbody>
                  {STYLES.map((s) => {
                    const f = runs?.[s.id]?.final;
                    return (
                      <tr key={s.id}>
                        <td className="desc">
                          <a
                            href={`#/explorer?curator=${s.id}`}
                            style={{
                              display: "inline-flex",
                              alignItems: "center",
                              gap: 10,
                              textDecoration: "none",
                              fontWeight: 600,
                            }}
                          >
                            <Identicon seed={s.id} />
                            {s.name}
                          </a>
                        </td>
                        <td className="num">{f ? f.decisions : "…"}</td>
                        <td
                          className={`num ${f ? signClass(f.vault - f.hodl) : ""}`}
                        >
                          {f ? pct((f.vault - f.hodl) / f.hodl) : "…"}
                        </td>
                        <td
                          className={`num ${f ? signClass(f.valueAdded / f.vault, 5e-6) : ""}`}
                          style={{ fontWeight: 700 }}
                        >
                          {f ? pct(f.valueAdded / f.vault) : "…"}
                        </td>
                        <td className="num">
                          {f
                            ? f.feePpm > 0
                              ? `${(f.feePpm / 10_000).toFixed(2)}%`
                              : "no"
                            : "…"}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
          <div className="cta-row" style={{ marginTop: 24 }}>
            <a className="btn" href="#/explorer">
              Open the explorer →
            </a>
          </div>
        </div>
      </section>

      <section className="section">
        <div className="wrap grid-2" style={{ alignItems: "start" }}>
          <div className="section-head" style={{ marginBottom: 0 }}>
            <span className="eyebrow">Built as a Uniswap v4 hook</span>
            <h2 className="h-section">
              A normal pool for traders. A ledger for LPs.
            </h2>
            <p className="lede">
              No dynamic fees, no custom curve, no swap deltas, so the pool
              routes like any v4 pool. The hook is also the vault: only it can
              add or remove liquidity, so no decision can bypass the ledger.
            </p>
          </div>
          <div className="book">
            <table className="ledger">
              <thead>
                <tr>
                  <th>Hook</th>
                  <th>Job</th>
                </tr>
              </thead>
              <tbody>
                <tr>
                  <td>beforeInitialize</td>
                  <td className="desc">Binds one static-fee ERC-20 pool</td>
                </tr>
                <tr>
                  <td>before{"{Add,Remove}"}Liquidity</td>
                  <td className="desc">Only the vault can change liquidity</td>
                </tr>
                <tr>
                  <td>beforeSwap</td>
                  <td className="desc">
                    Stores the pre-swap price, watches for sandwiches
                  </td>
                </tr>
                <tr>
                  <td>afterSwap</td>
                  <td className="desc">
                    Marks both shadows along the real price path
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>
    </>
  );
}
