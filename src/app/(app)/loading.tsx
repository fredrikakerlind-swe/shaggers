/** Shown immediately while the next page loads, so every tap gives feedback. */
export default function Loading() {
  return (
    <div className="animate-pulse space-y-4" aria-busy="true" aria-live="polite">
      <div className="h-7 w-2/3 rounded-lg bg-black/10" />
      <div className="space-y-3 rounded-2xl bg-white p-4 ring-1 ring-black/5">
        <div className="h-4 w-1/3 rounded bg-black/10" />
        <div className="h-6 w-3/4 rounded bg-black/10" />
        <div className="h-12 rounded-xl bg-black/5" />
        <div className="h-12 rounded-xl bg-black/5" />
      </div>
      <div className="h-24 rounded-2xl bg-white ring-1 ring-black/5" />
    </div>
  );
}
