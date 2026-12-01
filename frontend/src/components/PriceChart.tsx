import { useMemo } from "react";
import type { Meta, Run } from "../lib/replay";
import { priceAt, timeAt } from "../lib/replay";
import { usd } from "../lib/format";

const W = 760;
const H = 340;
const PAD = { l: 58, r: 14, t: 14, b: 30 };

interface Props {
  meta: Meta;
  run: Run;
  step: number;
  selected?: number | null;
}

export function PriceChart({ meta, run, step, selected }: Props) {
  const scale = useMemo(() => {
    const ticks = run.path.map((p) => p.tick);
    const lo = Math.min(...ticks) - 60;
    const hi = Math.max(...ticks) + 60;
    const pLo = priceAt(meta, lo);
    const pHi = priceAt(meta, hi);
    const maxStep = run.finalStep || meta.steps;
    const x = (s: number) => PAD.l + (s / maxStep) * (W - PAD.l - PAD.r);
    const y = (tick: number) => {
      const p = priceAt(meta, tick);
      const v = PAD.t + ((pHi - p) / (pHi - pLo)) * (H - PAD.t - PAD.b);
      return Math.max(PAD.t, Math.min(H - PAD.b, v));
    };
    return { x, y, pLo, pHi, maxStep, lo, hi };
  }, [meta, run]);

  const { x, y, pLo, pHi, maxStep } = scale;

  const line = useMemo(() => run.path.map((p, i) => `${i ? "L" : "M"}${x(p.step).toFixed(1)},${y(p.tick).toFixed(1)}`).join(""), [run, x, y]);

  const shown = run.path.filter((p) => p.step <= step);
  const lineNow = shown.map((p, i) => `${i ? "L" : "M"}${x(p.step).toFixed(1)},${y(p.tick).toFixed(1)}`).join("");
  const head = shown[shown.length - 1];

  const bands = run.ranges
    .map((r, i) => {
      const end = i + 1 < run.ranges.length ? run.ranges[i + 1].step : maxStep;
      if (r.step > step) return null;
      const e = Math.min(end, step);
      return { x0: x(r.step), x1: x(e), y0: y(r.upper), y1: y(r.lower), key: i };
    })
    .filter(Boolean) as { x0: number; x1: number; y0: number; y1: number; key: number }[];

  const yTicks = [0, 1, 2, 3, 4].map((i) => pLo + ((pHi - pLo) * i) / 4);
  const xTicks = [0, 1, 2, 3, 4].map((i) => (maxStep * i) / 4);

  return (
    <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="ETH price over the replayed week with the curator's range">
      {yTicks.map((p) => {
        const v = PAD.t + ((pHi - p) / (pHi - pLo)) * (H - PAD.t - PAD.b);
        return (
          <g key={p}>
            <line x1={PAD.l} x2={W - PAD.r} y1={v} y2={v} stroke="var(--rule)" strokeWidth="1" />
            <text x={PAD.l - 8} y={v + 4} textAnchor="end" fontSize="11" fill="var(--muted)" fontFamily="var(--mono)">
              {usd(p)}
            </text>
          </g>
        );
      })}
      {xTicks.map((s, i) => (
        <text key={s} x={x(s)} y={H - 8} textAnchor={i === 0 ? "start" : i === xTicks.length - 1 ? "end" : "middle"} fontSize="11" fill="var(--muted)" fontFamily="var(--mono)">
          {new Date(timeAt(meta, s) * 1000).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" })}
        </text>
      ))}

      {bands.map((b) => (
        <g key={b.key}>
          <rect x={b.x0} y={b.y0} width={Math.max(0.5, b.x1 - b.x0)} height={Math.max(0.5, b.y1 - b.y0)} fill="var(--band)" />
          <line x1={b.x0} x2={b.x1} y1={b.y0} y2={b.y0} stroke="var(--band-edge)" strokeWidth="1" />
          <line x1={b.x0} x2={b.x1} y1={b.y1} y2={b.y1} stroke="var(--band-edge)" strokeWidth="1" />
        </g>
      ))}

      <path d={line} fill="none" stroke="var(--rule-strong)" strokeWidth="1" />
      <path d={lineNow} fill="none" stroke="var(--ink)" strokeWidth="1.6" strokeLinejoin="round" />

      {run.decisions.map((d) => {
        if (d.openStep > step) return null;
        const settled = d.settleStep <= step;
        const color = !settled ? "var(--muted)" : d.alpha > 1e-6 ? "var(--gain)" : d.alpha < -1e-6 ? "var(--loss)" : "var(--muted)";
        const cx = x(d.openStep);
        const cy = y(d.openTick);
        const isSel = selected === d.n;
        const lineOpacity = isSel ? 0.9 : run.decisions.length > 40 ? 0.07 : 0.25;
        return (
          <g key={d.n}>
            <line x1={cx} x2={cx} y1={PAD.t} y2={H - PAD.b} stroke={color} strokeOpacity={lineOpacity} strokeWidth="1" />
            <circle cx={cx} cy={cy} r={isSel ? 6 : run.decisions.length > 40 ? 2.6 : 4} fill={color} stroke="var(--card)" strokeWidth="1.5" />
          </g>
        );
      })}

      {head && (
        <g>
          <line x1={x(head.step)} x2={x(head.step)} y1={PAD.t} y2={H - PAD.b} stroke="var(--accent)" strokeWidth="1" strokeDasharray="3 3" />
          <circle cx={x(head.step)} cy={y(head.tick)} r="4" fill="var(--accent)" />
        </g>
      )}
    </svg>
  );
}
