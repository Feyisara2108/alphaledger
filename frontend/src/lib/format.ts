export function pct(x: number, digits = 2): string {
  const s = (x * 100).toFixed(digits);
  if (Number(s) === 0) return `${(0).toFixed(digits)}%`;
  return `${x > 0 ? "+" : ""}${s}%`;
}

export function signedUsd(x: number, digits = 2): string {
  const s = usd(Math.abs(x), digits);
  if (Number(Math.abs(x).toFixed(digits)) === 0) return usd(0, digits);
  return `${x > 0 ? "+" : "−"}${s}`;
}

export function signClass(x: number, eps = 1e-6): string {
  if (x > eps) return "gain";
  if (x < -eps) return "loss";
  return "muted";
}

export function usd(x: number, digits = 0): string {
  return `$${x.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits })}`;
}

export function num(x: number, digits = 4): string {
  return x.toLocaleString("en-US", { maximumFractionDigits: digits });
}

export function dateTime(ts: number): string {
  return new Date(ts * 1000).toLocaleString("en-US", {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
    timeZone: "UTC",
  });
}

export function shortAddr(a: string): string {
  return `${a.slice(0, 6)}…${a.slice(-4)}`;
}
