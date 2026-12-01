const A = [".#####.", "##...##", "##...##", "#######", "##...##", "##...##", "##...##"];

export function Logo({ size = 28 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" className="identicon">
      <rect width="32" height="32" rx="4" fill="var(--brand)" />
      {A.flatMap((row, r) =>
        [...row].map((c, k) => (c === "#" ? <rect key={`${r}-${k}`} x={5.5 + k * 3} y={5.5 + r * 3} width="3" height="3" fill="var(--on-brand)" /> : null)),
      )}
    </svg>
  );
}

const COLORS = ["#1f4fe0", "#0f8a8a", "#b7791f", "#c2410c", "#4b5563", "#12924f"];

function hash(s: string): number {
  let h = 2166136261;
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

// 5x5 mirrored grid, seeded from the name
export function Identicon({ seed, size = 22 }: { seed: string; size?: number }) {
  const h = hash(seed);
  const color = COLORS[h % COLORS.length];
  const cells: JSX.Element[] = [];
  let bit = 0;
  for (let r = 0; r < 5; r++) {
    for (let c = 0; c < 3; c++) {
      const on = (hash(seed + bit++) & 1) === 1;
      if (!on) continue;
      cells.push(<rect key={`${r}-${c}`} x={c * 4} y={r * 4} width="4" height="4" fill={color} />);
      if (c < 2) cells.push(<rect key={`${r}-${4 - c}`} x={(4 - c) * 4} y={r * 4} width="4" height="4" fill={color} />);
    }
  }
  return (
    <svg width={size} height={size} viewBox="-2 -2 24 24" aria-hidden="true" className="identicon">
      <rect x="-2" y="-2" width="24" height="24" fill="var(--paper-lift)" />
      {cells}
    </svg>
  );
}
