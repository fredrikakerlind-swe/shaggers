import { GreenJacket } from "@/components/GreenJacket";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import type { StartlistRow, TeeGroup } from "@/lib/startlist";

/** The whole published start list, with my own ball highlighted. */
export function Startlist({ groups, myId, t, jackets }: { groups: TeeGroup<StartlistRow>[]; myId: string; t: Dict; jackets?: Map<string, number[]> }) {
  return (
    <ol className="space-y-2">
      {groups.map((g) => {
        const mine = g.players.some((p) => p.member_id === myId);
        return (
          <li key={g.groupNo} className={`rounded-xl p-3 ${mine ? "bg-green-50 ring-2 ring-green-700" : "bg-gray-50"}`}>
            <p className="flex justify-between font-semibold">
              <span>{g.time}</span>
              <span className="text-sm font-normal text-gray-600">{fmt(t.startlist.ball, { n: g.number })}</span>
            </p>
            <ul className="mt-1">
              {g.players.map((p) => (
                <li key={p.member_id} className={p.member_id === myId ? "font-semibold" : ""}>
                  {p.members?.full_name ?? "?"}
                  <GreenJacket years={jackets?.get(p.member_id)} />
                  {p.team && <span className="ml-1 text-sm text-gray-600">({fmt(t.startlist.team, { t: p.team })})</span>}
                </li>
              ))}
            </ul>
          </li>
        );
      })}
    </ol>
  );
}

/** "Your tee time 14:20 · Ball 3 · With Anna, Carl and David" */
export function MyTeeTime({ groups, myId, t }: { groups: TeeGroup<StartlistRow>[]; myId: string; t: Dict }) {
  const g = groups.find((x) => x.players.some((p) => p.member_id === myId));
  if (!g) return <p className="text-sm text-gray-600">{t.startlist.notPlaced}</p>;
  const me = g.players.find((p) => p.member_id === myId)!;
  const others = g.players.filter((p) => p.member_id !== myId);
  const names = (list: StartlistRow[]) => list.map((p) => p.members?.full_name ?? "?").join(", ");
  const partner = me.team ? others.filter((p) => p.team === me.team) : [];
  return (
    <div className="rounded-xl bg-green-800 p-4 text-white">
      <p className="text-xl font-bold">🕑 {fmt(t.startlist.yourTime, { time: g.time })}</p>
      <p className="text-sm text-green-100">{fmt(t.startlist.yourBall, { n: g.number })}</p>
      <p className="mt-1">{others.length ? fmt(t.startlist.with, { names: names(others) }) : t.startlist.alone}</p>
      {me.team && partner.length > 0 && (
        <p className="text-sm text-green-100">{fmt(t.startlist.team, { t: me.team })}: {names(partner)}</p>
      )}
    </div>
  );
}
