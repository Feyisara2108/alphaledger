import { useEffect, useMemo, useRef, useState } from "react";
import { PriceChart } from "../components/PriceChart";
import { Identicon } from "../components/Pixel";
import { STYLES, loadMeta, loadRun, priceAt, timeAt } from "../lib/replay";
import type { Meta, Run, State, Style } from "../lib/replay";
import { dateTime, num, pct, signClass, usd } from "../lib/format";

const WEEK_SECONDS = 40;

function stateAt(run: Run, step: number): State | null {
  if (step >= run.finalStep) return run.final;
  let s: State | null = null;
  for (const d of run.decisions) if (d.settleStep <= step) s = d.after;
  return s;
}

function Bar({ value, max }: { value: number; max: number }) {
  const w = Math.min(50, (Math.abs(value) / max) * 50);
  const left = value >= 0 ? 50 : 50 - w;
  return (
    <div className="bar-track" aria-hidden="true">
      <div style={{ position: "absolute", left: "50%", top: 0, bottom: 0, width: 1, background: "var(--rule-strong)" }} />
      <div className="bar-fill" style={{ left: `${left}%`, width: `${w}%`, background: value >= 0 ? "var(--gain)" : "var(--loss)" }} />
    </div>
  );
}

export function Explorer() {
  const [style, setStyle] = useState<Style>(() => {
    const q = new URLSearchParams(window.location.hash.split("?")[1] || "").get("curator") as Style | null;
    return q && STYLES.some((s) => s.id === q) ? q : "recenter";
  });
  const [meta, setMeta] = useState<Meta | null>(null);
  const [run, setRun] = useState<Run | null>(null);
  const [step, setStep] = useState<number>(Number.MAX_SAFE_INTEGER);
  const [playing, setPlaying] = useState(false);
  const [speed, setSpeed] = useState(1);
  const [selected, setSelected] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const raf = useRef<number>(0);

  useEffect(() => {
    loadMeta().then(setMeta).catch((e) => setError(String(e)));
  }, []);

  useEffect(() => {
    setRun(null);
    setSelected(null);
    loadRun(style)
      .then((r) => {
        setRun(r);
        setStep((s) => Math.min(s, r.finalStep));
      })
      .catch((e) => setError(String(e)));
  }, [style]);

  useEffect(() => {
    if (!playing || !run) return;
    let last = performance.now();
    const tick = (now: number) => {
      const dt = (now - last) / 1000;
      last = now;
      setStep((s) => {
        const next = s + (run.finalStep / WEEK_SECONDS) * speed * dt;
        if (next >= run.finalStep) {
          setPlaying(false);
          return run.finalStep;
        }
        return next;
      });
      raf.current = requestAnimationFrame(tick);
    };
    raf.current = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf.current);
  }, [playing, run, speed]);

  const now = Math.floor(Math.min(step, run?.finalStep ?? 0));
  const state = run ? stateAt(run, now) : null;
  const done = run ? now >= run.finalStep : false;

  const price = useMemo(() => {
    if (!run || !meta) return 0;
    let t = 0;
    for (const p of run.path) {
      if (p.step > now) break;
      t = p.tick;
    }
    return priceAt(meta, t);
  }, [run, meta, now]);

  const replay = () => {
    setStep(0);
    setSelected(null);
    setPlaying(true);
  };

  if (error) return <div className="wrap section">Couldn't load the replay data: {error}</div>;

  const styleInfo = STYLES.find((s) => s.id === style)!;
  const rows = run ? run.decisions.filter((d) => d.openStep <= now) : [];

  const compare = state
    ? [
        { label: "HODL benchmark", sub: "vault vs. holding the deposit", v: (state.vault - state.hodl) / state.hodl },
        { label: "Full-range benchmark", sub: "vault vs. a passive full-range position", v: (state.vault - state.twin) / state.twin },
        { label: "AlphaLedger value added", sub: "vault vs. its own never-acted self", v: state.valueAdded / state.vault, ours: true },
      ]
    : [];
  const maxAbs = Math.max(0.005, ...compare.map((c) => Math.abs(c.v)));

  return (
    <>
      <section className="section" style={{ paddingBottom: 32, borderBottom: "none" }}>
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">Explorer · real Unichain data</span>
            <h1 className="h-section">Replay a real week of ETH, one decision at a time.</h1>
            <p className="lede">
              {meta ? `${meta.swaps.toLocaleString()} real swaps` : "Real swaps"} from the Unichain ETH/USDC v4 pool,{" "}
              {meta ? `${dateTime(meta.fromTime)} to ${dateTime(meta.toTime)} UTC` : "one week"}. Pick a curator and watch AlphaLedger grade
              every move. The numbers come from the hook's own Solidity, run in Foundry along this exact price path.
            </p>
          </div>

          <div className="row" style={{ justifyContent: "space-between", marginBottom: 16 }}>
            <div className="tabs" role="tablist">
              {STYLES.map((s) => (
                <button
                  key={s.id}
                  role="tab"
                  aria-selected={style === s.id}
                  className={style === s.id ? "active" : ""}
                  onClick={() => {
                    setPlaying(false);
                    setStyle(s.id);
                  }}
                >
                  <Identicon seed={s.id} size={18} />
                  {s.name}
                </button>
              ))}
            </div>
            <span className="muted" style={{ fontSize: 14 }}>
              {styleInfo.blurb}
            </span>
          </div>

          <div className="explorer">
            <div style={{ display: "grid", gap: 16 }}>
              <div className="chart-card">
                <div className="row" style={{ justifyContent: "space-between", padding: "0 2px 8px" }}>
                  <span className="mono" style={{ fontSize: 13 }}>
                    {meta && run ? dateTime(timeAt(meta, now)) + " UTC" : "…"}
                  </span>
                  <span className="mono" style={{ fontSize: 13 }}>
                    ETH {usd(price, 2)}
                  </span>
                </div>
                {meta && run ? <PriceChart meta={meta} run={run} step={now} selected={selected} /> : <div style={{ height: 300 }} />}
                <div className="chart-legend">
                  <span>
                    <i style={{ background: "var(--band)", border: "1px solid var(--band-edge)" }} />
                    curator's range
                  </span>
                  <span>
                    <i style={{ background: "var(--gain)" }} />
                    decision added value
                  </span>
                  <span>
                    <i style={{ background: "var(--loss)" }} />
                    decision lost value
                  </span>
                </div>
                <div className="controls">
                  <button className="btn small" onClick={() => (playing ? setPlaying(false) : done ? replay() : setPlaying(true))} disabled={!run}>
                    {playing ? "Pause" : done ? "Replay week" : "Play"}
                  </button>
                  <input
                    type="range"
                    min={0}
                    max={run?.finalStep ?? 1}
                    value={now}
                    onChange={(e) => {
                      setPlaying(false);
                      setStep(Number(e.target.value));
                    }}
                    aria-label="Position in the week"
                  />
                  <select value={speed} onChange={(e) => setSpeed(Number(e.target.value))} aria-label="Speed" className="mono" style={{ border: "1px solid var(--rule)", background: "var(--card)", borderRadius: 8, padding: "6px 8px" }}>
                    <option value={0.5}>0.5×</option>
                    <option value={1}>1×</option>
                    <option value={2}>2×</option>
                    <option value={4}>4×</option>
                  </select>
                </div>
              </div>

              <div className="card">
                <span className="eyebrow">{done ? "Verdict for the week" : "Verdict so far"}</span>
                {state ? (
                  <div className="compare">
                    {compare.map((c) => (
                      <div className="compare-row" key={c.label}>
                        <div>
                          <div style={{ fontWeight: c.ours ? 700 : 500 }}>{c.label}</div>
                          <div className="muted" style={{ fontSize: 13 }}>
                            {c.sub}
                          </div>
                        </div>
                        <Bar value={c.v} max={maxAbs} />
                        <span className={`mono ${signClass(c.v)}`} style={{ fontWeight: c.ours ? 700 : 500, minWidth: 64, textAlign: "right" }}>
                          {pct(c.v)}
                        </span>
                      </div>
                    ))}
                    <p className="muted" style={{ fontSize: 14 }}>
                      {state.feePpm > 0
                        ? `Curator paid ${num(state.feePpm / 10_000, 3)}% of vault shares.`
                        : "Curator paid nothing."}{" "}
                      {state.decisions > 0 && `${state.wins} of ${state.decisions} decisions added value on their own.`}
                    </p>
                  </div>
                ) : (
                  <p className="muted">Nothing is settled yet. Values appear when the first decision settles.</p>
                )}
              </div>
            </div>

            <div className="book">
              <div className="book-head">
                <span className="book-title">Decision ledger</span>
                <span className="mono muted" style={{ fontSize: 12 }}>
                  {rows.length} {rows.length === 1 ? "entry" : "entries"}
                </span>
              </div>
              <div className="ledger-scroll">
                {rows.length === 0 ? (
                  <p className="muted" style={{ padding: 18 }}>
                    {style === "passive" ? "This curator never acts, so there's nothing to record and nothing to pay." : "No decisions yet."}
                  </p>
                ) : (
                  <table className="ledger">
                    <thead>
                      <tr>
                        <th>#</th>
                        <th>Opened (UTC)</th>
                        <th>Range</th>
                        <th className="num">Alpha</th>
                      </tr>
                    </thead>
                    <tbody>
                      {[...rows].reverse().map((d) => {
                        const settled = d.settleStep <= now;
                        const a = d.alpha / d.after.vault;
                        return (
                          <tr
                            key={d.n}
                            className={settled ? "" : "pending"}
                            onMouseEnter={() => setSelected(d.n)}
                            onMouseLeave={() => setSelected(null)}
                            style={{ cursor: "default" }}
                          >
                            <td>{d.n}</td>
                            <td>{meta ? dateTime(timeAt(meta, d.openStep)) : ""}</td>
                            <td>
                              {meta ? `${usd(priceAt(meta, d.lower))}–${usd(priceAt(meta, d.upper))}` : ""}
                            </td>
                            <td className={`num ${settled ? signClass(a, 5e-6) : ""}`}>{settled ? pct(a, 3) : "open"}</td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                )}
              </div>
              <div className="book-foot">
                <span>Sum of decision alphas</span>
                <span className={state ? signClass(state.cumAlpha / state.vault, 5e-6) : ""}>{state ? pct(state.cumAlpha / state.vault, 3) : "—"}</span>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section className="section" style={{ paddingTop: 24 }}>
        <div className="wrap grid-3">
          <div className="card">
            <h3 className="h-card">Benchmarks measure the market</h3>
            <p className="muted">
              ETH fell about 6% this week. Holding and full-range positions lose less in a drop than any concentrated range, so both benchmarks
              grade every curator, even one who never acted, as a loser.
            </p>
          </div>
          <div className="card">
            <h3 className="h-card">AlphaLedger measures the curator</h3>
            <p className="muted">
              Value added compares the vault with itself had the curator never acted. The passive curator scores exactly zero, and active
              curators carry only the part of the result their own decisions caused.
            </p>
          </div>
          <div className="card">
            <h3 className="h-card">The ledger explains it</h3>
            <p className="muted">
              Each row is one decision against the range it replaced. Moves that each look fine can still add up to a loss, for example by piling
              into a falling asset. That's why pay follows the total, not the sum of rows.
            </p>
          </div>
        </div>
      </section>
    </>
  );
}
