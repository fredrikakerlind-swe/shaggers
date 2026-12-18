/** A small green blazer, the Green Jacket. Drawn as SVG so it looks the same on every phone. */
export function JacketIcon({ className = "" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden className={`inline-block h-[1.15em] w-[1.15em] shrink-0 align-[-0.2em] ${className}`}>
      {/* body and sleeves */}
      <path d="M8.6 3.2 3.6 5.6 1.8 19.6l2.9.6L6 11.3 6.3 21h11.4l.3-9.7 1.3 8.9 2.9-.6-1.8-14-5-2.4L12 9.2Z" fill="#15803d" stroke="#14532d" strokeWidth=".7" strokeLinejoin="round" />
      {/* shirt */}
      <path d="M8.6 3.2h6.8L12 9.2Z" fill="#fff" />
      {/* lapels */}
      <path d="M8.6 3.2 7.6 7.6l2 .6-1 1.4L12 14.6 12 9.2Z" fill="#166534" stroke="#14532d" strokeWidth=".5" strokeLinejoin="round" />
      <path d="M15.4 3.2l1 4.4-2 .6 1 1.4L12 14.6 12 9.2Z" fill="#166534" stroke="#14532d" strokeWidth=".5" strokeLinejoin="round" />
      {/* gold buttons and pocket */}
      <circle cx="12" cy="16.4" r=".9" fill="#facc15" />
      <circle cx="12" cy="18.9" r=".9" fill="#facc15" />
      <path d="M14.6 15.6h2.2" stroke="#14532d" strokeWidth=".7" strokeLinecap="round" />
    </svg>
  );
}

/** Jacket(s) after a winner's name: one jacket, with "×2" for several wins. Tap/hover shows the years. */
export function GreenJacket({ years, label = "Green Jacket" }: { years: number[] | undefined; label?: string }) {
  if (!years?.length) return null;
  const title = `${label} ${[...years].sort().join(", ")}`;
  return (
    <span title={title} aria-label={title} className="ml-1 inline-flex items-center whitespace-nowrap">
      <JacketIcon />
      {years.length > 1 && <span className="ml-0.5 text-[0.7em] font-bold text-green-800">×{years.length}</span>}
    </span>
  );
}

export type JacketRow = { year: number; member_id: string | null; winner_name: string };

/** member id → the years that member won the Green Jacket */
export function jacketsByMember(rows: JacketRow[]) {
  const map = new Map<string, number[]>();
  for (const r of rows) if (r.member_id) map.set(r.member_id, [...(map.get(r.member_id) ?? []), r.year]);
  return map;
}
