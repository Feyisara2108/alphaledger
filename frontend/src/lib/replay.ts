// Loads the replay runs exported by test/Replay.t.sol (EXPORT_REPLAY=true). Values are token1 wei.

export type Style = "passive" | "recenter" | "trend" | "hyperactive";

export const STYLES: { id: Style; name: string; blurb: string }[] = [
  { id: "passive", name: "Passive", blurb: "Sets a ±3% range and never touches it." },
  { id: "recenter", name: "Recenter", blurb: "±3% range, recentred whenever the price leaves it." },
  { id: "trend", name: "Trend", blurb: "When the price leaves, tilts the new range toward the move." },
  { id: "hyperactive", name: "Hyperactive", blurb: "±0.6% range that chases every move." },
];

export interface Meta {
  pool: string;
  poolId: string;
  swaps: number;
  fromBlock: number;
  toBlock: number;
  fromTime: number;
  toTime: number;
  startTick: number;
  startPrice: number;
  steps: number;
  every: number;
  stepBlocks: number[];
}

export interface State {
  vault: number;
  never: number;
  hodl: number;
  twin: number;
  lastAlpha: number;
  cumAlpha: number;
  valueAdded: number;
  decisions: number;
  wins: number;
  feePpm: number;
}

export interface Decision {
  n: number;
  openStep: number;
  openTick: number;
  lower: number;
  upper: number;
  settleStep: number;
  alpha: number;
  after: State;
}

export interface Run {
  style: Style;
  path: { step: number; tick: number }[];
  ranges: { step: number; lower: number; upper: number }[];
  decisions: Decision[];
  final: State;
  finalStep: number;
  initial: { lower: number; upper: number };
}

const WEI = 1e18;

function parseState(f: string[]): State {
  const n = f.map(Number);
  return {
    vault: n[0] / WEI,
    never: n[1] / WEI,
    hodl: n[2] / WEI,
    twin: n[3] / WEI,
    lastAlpha: n[4] / WEI,
    cumAlpha: n[5] / WEI,
    valueAdded: n[6] / WEI,
    decisions: n[7],
    wins: n[8],
    feePpm: n[9],
  };
}

export function parseRun(style: Style, csv: string): Run {
  const path: Run["path"] = [];
  const ranges: Run["ranges"] = [];
  const opens: { step: number; tick: number; lower: number; upper: number; state: State }[] = [];
  let final: State | null = null;
  let finalStep = 0;
  let initial = { lower: 0, upper: 0 };

  for (const line of csv.split("\n")) {
    if (!line || line.startsWith("#")) continue;
    const f = line.split(",");
    const step = Number(f[1]);
    if (f[0] === "p") path.push({ step, tick: Number(f[2]) });
    else if (f[0] === "r") {
      initial = { lower: Number(f[2]), upper: Number(f[3]) };
      ranges.push({ step: 0, ...initial });
    } else if (f[0] === "d") {
      const lower = Number(f[3]);
      const upper = Number(f[4]);
      ranges.push({ step, lower, upper });
      opens.push({ step, tick: Number(f[2]), lower, upper, state: parseState(f.slice(6)) });
    } else if (f[0] === "f") {
      finalStep = step;
      final = parseState(f.slice(2));
    }
  }
  if (!final) throw new Error(`no final line for ${style}`);
  const last = final;

  // a rebalance settles the previous decision and opens the next one
  const decisions: Decision[] = opens.map((o, i) => {
    const next = opens[i + 1];
    const settled = next ? next.state : last;
    return {
      n: i + 1,
      openStep: o.step,
      openTick: o.tick,
      lower: o.lower,
      upper: o.upper,
      settleStep: next ? next.step : finalStep,
      alpha: settled.lastAlpha,
      after: settled,
    };
  });

  return { style, path, ranges, decisions, final, finalStep, initial };
}

const cache = new Map<string, Promise<unknown>>();

function load<T>(key: string, fn: () => Promise<T>): Promise<T> {
  if (!cache.has(key)) cache.set(key, fn());
  return cache.get(key) as Promise<T>;
}

const base = import.meta.env.BASE_URL;

export function loadMeta(): Promise<Meta> {
  return load("meta", () => fetch(`${base}replay/meta.json`).then((r) => r.json()));
}

export function loadRun(style: Style): Promise<Run> {
  return load(style, () =>
    fetch(`${base}replay/${style}.csv`)
      .then((r) => r.text())
      .then((t) => parseRun(style, t)),
  );
}

export function loadAllRuns(): Promise<Record<Style, Run>> {
  return Promise.all(STYLES.map((s) => loadRun(s.id))).then((runs) => {
    const out = {} as Record<Style, Run>;
    runs.forEach((r) => (out[r.style] = r));
    return out;
  });
}

export function priceAt(meta: Meta, tick: number): number {
  return meta.startPrice * Math.pow(1.0001, tick);
}

export function timeAt(meta: Meta, step: number): number {
  const i = Math.min(Math.floor(step / meta.every), meta.stepBlocks.length - 1);
  return meta.fromTime + (meta.stepBlocks[i] - meta.fromBlock);
}
