import { Card } from "@/components/Card";
import { fmt } from "@/lib/i18n";
import { getCurrentSeason, getMemberSession } from "@/lib/session";
import type { LeaderboardRow } from "@/lib/types";

export default async function LeaderboardPage() {
  const { supabase, member, t } = await getMemberSession();
  const season = await getCurrentSeason();
  if (!season) return null;
  const { data } = await supabase
    .from("season_leaderboard")
    .select("*")
    .eq("season_id", season.id)
    .order("total_points", { ascending: false })
    .order("hcp", { ascending: true, nullsFirst: false });
  const rows = (data ?? []) as LeaderboardRow[];

  return (
    <>
      <h1 className="text-2xl font-bold">{fmt(t.board.title, { year: season.year })}</h1>
      <p className="-mt-3 text-sm text-gray-600">{fmt(t.board.subtitle, { n: season.best_scores_count })}</p>
      <Card className="!p-0">
        {rows.length === 0 ? (
          <p className="p-4 text-gray-500">{t.board.empty}</p>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs text-gray-500">
                <th className="px-3 py-2">{t.board.rank}</th>
                <th>{t.board.player}</th>
                <th className="text-right">{t.board.scores}</th>
                <th className="px-3 text-right">{t.board.total}</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r, i) => (
                <tr key={r.member_id} className={`border-t ${r.member_id === member.id ? "bg-green-50 font-semibold" : ""}`}>
                  <td className="px-3 py-2">{i === 0 ? "🧥" : i + 1}</td>
                  <td>{r.full_name}</td>
                  <td className="text-right text-gray-600">{r.counting_scores}/{season.best_scores_count}</td>
                  <td className="px-3 text-right font-bold">{r.total_points ?? 0}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>
    </>
  );
}
