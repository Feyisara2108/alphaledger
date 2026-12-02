export function Logo({ size = 28 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" className="logo">
      <rect width="32" height="32" rx="7" fill="var(--brand)" />
      <path d="M7 22.5 L13 15.5 L17.5 19 L25 10" fill="none" stroke="var(--on-brand)" strokeWidth="2.8" strokeLinecap="round" strokeLinejoin="round" />
      <circle cx="25" cy="10" r="2.4" fill="var(--on-brand)" />
    </svg>
  );
}
