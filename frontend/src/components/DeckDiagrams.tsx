const MONO = "var(--mono)";
const SANS = "var(--sans)";

function Arrow({ id }: { id: string }) {
  return (
    <marker
      id={id}
      viewBox="0 0 10 10"
      refX="9"
      refY="5"
      markerWidth="7"
      markerHeight="7"
      orient="auto-start-reverse"
    >
      <path d="M0 0 L10 5 L0 10 z" fill="var(--muted)" />
    </marker>
  );
}

// the old range keeps living as a dashed shadow after the curator moves; at the next move both are valued
export function ShadowDiagram() {
  const path =
    "M20 120 C60 100 90 150 130 130 S200 110 240 140 S290 190 320 200 S380 230 420 215 S480 200 520 225 S580 240 620 220 S680 210 700 215";
  return (
    <svg
      viewBox="0 0 770 320"
      className="diagram"
      role="img"
      aria-label="A curator moves the range; the old range continues as a shadow until the next move settles the decision"
    >
      <defs>
        <Arrow id="sh-a" />
      </defs>
      <line x1="20" x2="700" y1="290" y2="290" stroke="var(--rule-strong)" />
      <text
        x="700"
        y="310"
        textAnchor="end"
        fontSize="12"
        fill="var(--muted)"
        fontFamily={SANS}
      >
        time →
      </text>

      <rect
        x="20"
        y="85"
        width="280"
        height="90"
        fill="var(--paper-lift)"
        stroke="var(--rule-strong)"
      />
      <text x="28" y="78" fontSize="13" fill="var(--muted)" fontFamily={MONO}>
        old range
      </text>

      <rect
        x="300"
        y="85"
        width="300"
        height="90"
        fill="none"
        stroke="var(--muted)"
        strokeDasharray="6 5"
        strokeWidth="1.5"
      />
      <text x="308" y="78" fontSize="13" fill="var(--muted)" fontFamily={MONO}>
        shadow: "if you hadn't moved"
      </text>

      <rect
        x="300"
        y="170"
        width="300"
        height="80"
        fill="var(--band)"
        stroke="var(--band-edge)"
      />
      <text x="308" y="268" fontSize="13" fill="var(--brand)" fontFamily={MONO}>
        new range (real vault)
      </text>

      <path d={path} fill="none" stroke="var(--ink)" strokeWidth="2" />

      <line
        x1="300"
        x2="300"
        y1="40"
        y2="290"
        stroke="var(--brand)"
        strokeWidth="1.5"
      />
      <circle cx="300" cy="40" r="5" fill="var(--brand)" />
      <text
        x="300"
        y="26"
        textAnchor="middle"
        fontSize="13"
        fontWeight="600"
        fill="var(--ink)"
        fontFamily={SANS}
      >
        curator moves
      </text>

      <line
        x1="600"
        x2="600"
        y1="40"
        y2="290"
        stroke="var(--ink)"
        strokeWidth="1.5"
        strokeDasharray="4 4"
      />
      <circle cx="600" cy="40" r="5" fill="var(--ink)" />
      <text
        x="600"
        y="26"
        textAnchor="middle"
        fontSize="13"
        fontWeight="600"
        fill="var(--ink)"
        fontFamily={SANS}
      >
        next move: settle
      </text>

      <line
        x1="630"
        x2="630"
        y1="130"
        y2="210"
        stroke="var(--muted)"
        markerStart="url(#sh-a)"
        markerEnd="url(#sh-a)"
      />
      <text
        x="640"
        y="166"
        fontSize="14"
        fontWeight="700"
        fill="var(--gain)"
        fontFamily={MONO}
      >
        alpha
      </text>
      <text x="640" y="184" fontSize="11" fill="var(--muted)" fontFamily={MONO}>
        vault − shadow
      </text>
    </svg>
  );
}

function Box({
  x,
  y,
  w,
  h,
  title,
  sub,
  strong,
}: {
  x: number;
  y: number;
  w: number;
  h: number;
  title: string;
  sub?: string;
  strong?: boolean;
}) {
  return (
    <g>
      <rect
        x={x}
        y={y}
        width={w}
        height={h}
        rx="8"
        fill={strong ? "var(--band)" : "var(--card)"}
        stroke={strong ? "var(--band-edge)" : "var(--rule-strong)"}
      />
      <text
        x={x + w / 2}
        y={y + (sub ? h / 2 - 3 : h / 2 + 5)}
        textAnchor="middle"
        fontSize="15"
        fontWeight="600"
        fill="var(--ink)"
        fontFamily={SANS}
      >
        {title}
      </text>
      {sub && (
        <text
          x={x + w / 2}
          y={y + h / 2 + 16}
          textAnchor="middle"
          fontSize="11.5"
          fill="var(--muted)"
          fontFamily={MONO}
        >
          {sub}
        </text>
      )}
    </g>
  );
}

function Edge({
  d,
  label,
  lx,
  ly,
  anchor = "middle",
}: {
  d: string;
  label: string;
  lx: number;
  ly: number;
  anchor?: "start" | "middle" | "end";
}) {
  return (
    <g>
      <path
        d={d}
        fill="none"
        stroke="var(--muted)"
        strokeWidth="1.4"
        markerEnd="url(#ar-a)"
      />
      <text
        x={lx}
        y={ly}
        textAnchor={anchor}
        fontSize="12"
        fill="var(--ink-soft)"
        fontFamily={MONO}
      >
        {label}
      </text>
    </g>
  );
}

// who talks to whom: traders through the PoolManager, LPs and the curator straight to the hook-vault
export function ArchitectureDiagram() {
  return (
    <svg
      viewBox="0 0 900 380"
      className="diagram"
      role="img"
      aria-label="Traders swap through the PoolManager, which calls the hook; LPs and the curator act on the hook, which checks Chainlink"
    >
      <defs>
        <Arrow id="ar-a" />
      </defs>
      <Box x={20} y={40} w={150} h={60} title="Trader" />
      <Box x={20} y={160} w={150} h={60} title="LP" />
      <Box x={20} y={280} w={150} h={60} title="Curator" />

      <Box
        x={300}
        y={30}
        w={210}
        h={80}
        title="v4 PoolManager"
        sub="one normal pool"
      />

      <rect
        x="610"
        y="140"
        width="270"
        height="220"
        rx="10"
        fill="var(--band)"
        stroke="var(--band-edge)"
      />
      <text
        x="745"
        y="168"
        textAnchor="middle"
        fontSize="16"
        fontWeight="700"
        fill="var(--ink)"
        fontFamily={SANS}
      >
        AlphaLedger hook = vault
      </text>
      {[
        ["the vault's position", 196],
        ["decision shadow", 236],
        ["never-acted shadow", 276],
        ["ledger · fee · capacity", 316],
      ].map(([t, y]) => (
        <g key={t as string}>
          <rect
            x="630"
            y={(y as number) - 22}
            width="230"
            height="32"
            rx="6"
            fill="var(--card)"
            stroke="var(--rule)"
          />
          <text
            x="745"
            y={(y as number) - 1}
            textAnchor="middle"
            fontSize="12.5"
            fill="var(--ink-soft)"
            fontFamily={MONO}
          >
            {t}
          </text>
        </g>
      ))}

      <Box
        x={680}
        y={20}
        w={200}
        h={70}
        title="Chainlink ETH/USD"
        sub="price check"
      />

      <Edge d="M170 70 L296 70" label="swap" lx={233} ly={62} />
      <Edge d="M405 110 L405 165 L594 165" label="beforeSwap / afterSwap" lx={415} ly={156} anchor="start" />
      <Edge d="M650 138 L650 60 L514 60" label="modifyLiquidity" lx={530} ly={52} anchor="start" />
      <Edge d="M170 190 L594 245" label="deposit / withdraw" lx={300} ly={236} />
      <Edge d="M170 310 L594 320" label="rebalance (a decision)" lx={380} ly={334} />
      <Edge d="M790 90 L790 136" label="" lx={0} ly={0} />
    </svg>
  );
}

// value added vs. the never-acted vault over time; the fee is taken only above the previous peak
export function PayDiagram() {
  const pts: [number, number][] = [
    [40, 230],
    [120, 200],
    [200, 150],
    [280, 175],
    [360, 190],
    [440, 140],
    [520, 100],
    [600, 120],
    [680, 70],
  ];
  const line = pts.map(([x, y], i) => `${i ? "L" : "M"}${x},${y}`).join("");
  const hwm =
    "M40,230 L120,230 L120,200 L200,200 L200,150 L440,150 L440,140 L520,140 L520,100 L680,100 L680,70 L700,70";
  const paid = [200, 520, 680];
  return (
    <svg
      viewBox="0 0 720 300"
      className="diagram"
      role="img"
      aria-label="Value added rises and falls; the curator is paid only at new highs above the high-water mark"
    >
      <line x1="40" x2="700" y1="250" y2="250" stroke="var(--rule-strong)" />
      <text x="40" y="270" fontSize="12" fill="var(--muted)" fontFamily={SANS}>
        each point = a settled curator decision
      </text>
      <text x="46" y="246" fontSize="11" fill="var(--muted)" fontFamily={MONO}>
        0 = never acting
      </text>
      <path d={hwm} fill="none" stroke="var(--muted)" strokeDasharray="5 4" />
      <text x="452" y="164" fontSize="12" fill="var(--muted)" fontFamily={MONO}>
        high-water mark
      </text>
      <path d={line} fill="none" stroke="var(--brand)" strokeWidth="2.5" />
      {pts.map(([x, y]) => (
        <circle
          key={x}
          cx={x}
          cy={y}
          r="4.5"
          fill="var(--card)"
          stroke="var(--brand)"
          strokeWidth="2"
        />
      ))}
      {paid.map((x) => {
        const y = pts.find((p) => p[0] === x)![1];
        return (
          <g key={x}>
            <circle
              cx={x}
              cy={y}
              r="9"
              fill="none"
              stroke="var(--gain)"
              strokeWidth="2"
            />
            <text
              x={x}
              y={y - 16}
              textAnchor="middle"
              fontSize="12"
              fontWeight="700"
              fill="var(--gain)"
              fontFamily={SANS}
            >
              fee
            </text>
          </g>
        );
      })}
      <text x="300" y="212" fontSize="12" fill="var(--loss)" fontFamily={SANS}>
        below the peak: no fee
      </text>
      <text
        x="650"
        y="40"
        textAnchor="end"
        fontSize="13"
        fontWeight="600"
        fill="var(--brand)"
        fontFamily={SANS}
      >
        value added (vault − never-acted)
      </text>
    </svg>
  );
}

const WEEK = [
  { name: "Passive", hodl: -0.66, ours: 0 },
  { name: "Recenter", hodl: -1.82, ours: -1.18 },
  { name: "Trend", hodl: -1.82, ours: -1.18 },
  { name: "Hyperactive", hodl: -2.51, ours: -0.62 },
];

// what HODL blames on each curator vs. what AlphaLedger attributes to the curator
export function WeekBars() {
  const max = 2.6;
  const x0 = 150;
  const w = 520;
  const sx = (v: number) => (Math.abs(v) / max) * w;
  return (
    <svg
      viewBox="0 0 760 330"
      className="diagram"
      role="img"
      aria-label="For each curator style, the HODL loss is larger than the loss AlphaLedger attributes to the curator"
    >
      <g fontFamily={SANS} fontSize="13">
        <rect x={x0} y="6" width="14" height="14" fill="var(--rule-strong)" />
        <text x={x0 + 20} y="18" fill="var(--ink-soft)">
          HODL benchmark says
        </text>
        <rect x={x0 + 190} y="6" width="14" height="14" fill="var(--brand)" />
        <text x={x0 + 210} y="18" fill="var(--ink-soft)">
          AlphaLedger: curator's own share
        </text>
      </g>
      {WEEK.map((r, i) => {
        const y = 48 + i * 70;
        return (
          <g key={r.name}>
            <text
              x={x0 - 12}
              y={y + 22}
              textAnchor="end"
              fontSize="15"
              fontWeight="600"
              fill="var(--ink)"
              fontFamily={SANS}
            >
              {r.name}
            </text>
            <rect
              x={x0}
              y={y}
              width={sx(r.hodl)}
              height="18"
              fill="var(--rule-strong)"
            />
            <text
              x={x0 + sx(r.hodl) + 8}
              y={y + 14}
              fontSize="13"
              fill="var(--loss)"
              fontFamily={MONO}
            >
              {r.hodl.toFixed(2)}%
            </text>
            <rect
              x={x0}
              y={y + 22}
              width={Math.max(2, sx(r.ours))}
              height="18"
              fill="var(--brand)"
            />
            <text
              x={x0 + Math.max(2, sx(r.ours)) + 8}
              y={y + 36}
              fontSize="13"
              fill={r.ours < 0 ? "var(--loss)" : "var(--ink)"}
              fontFamily={MONO}
            >
              {r.ours === 0
                ? "0.00% · not the curator's fault"
                : `${r.ours.toFixed(2)}%`}
            </text>
          </g>
        );
      })}
      <line x1={x0} x2={x0} y1="40" y2="320" stroke="var(--rule-strong)" />
    </svg>
  );
}
