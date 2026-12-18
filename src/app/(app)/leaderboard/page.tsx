import { Card } from "@/components/Card";
import { GreenJacket, JacketIcon, jacketsByMember } from "@/components/GreenJacket";
import { fmt } from "@/lib/i18n";
import { getCurrentSeason, getGreenJackets, getMemberSession } from "@/lib/session";
import type { LeaderboardRow } from "@/lib/types";

export default async function LeaderboardPage() {
  const { supabase, member, t } = await getMemberSession();
  const [season, winners] = await Promise.all([getCurrentSeason(), getGreenJackets()]);
  const jackets = jacketsByMember(winners);
  const honours = (
    <Card>
      <h2 className="flex items-center gap-2 text-lg font-bold text-green-900"><JacketIcon className="!h-7 !w-7" /> {t.board.honours}</h2>
      <ol className="mt-2 divide-y divide-gray-200">
        {winners.map((w) => (
          <li key={w.year} className={`flex items-center gap-3 py-2 ${w.member_id === member.id ? "font-semibold" : ""}`}>
            <span className="w-12 font-bold tabular-nums text-green-800">{w.year}</span>
            <JacketIcon />
            <span className="flex-1">{w.winner_name}</span>
          </li>
        ))}
      </ol>
    </Card>
  );
  if (!season) return winners.length ? honours : null;
  // Peter decides (admin app → Settings): the whole table, or only your own score
  const { data: mode } = await supabase.from("app_settings").select("leaderboard_mode").maybeSingle<{ leaderboard_mode: string }>();
  const ownOnly = mode?.leaderboard_mode === "own";
  const { data } = await supabase
    .from("season_leaderboard")
    .select("*")
    .eq("season_id", season.id)
    .order("total_points", { ascending: false })
    .order("hcp", { ascending: true, nullsFirst: false });
  const rows = (data ?? []) as LeaderboardRow[];

  if (ownOnly) {
    const me = rows.find((r) => r.member_id === member.id);
    return (
      <>
        <h1 className="text-2xl font-bold">{fmt(t.board.ownTitle, { year: season.year })}</h1>
        <Card className="space-y-2 text-center">
          <p className="text-sm text-gray-600">{fmt(t.board.subtitle, { n: season.best_scores_count })}</p>
          <p className="text-5xl font-bold text-green-900">{me?.total_points ?? 0}</p>
          <p className="text-sm text-gray-600">{fmt(t.board.ownScores, { n: me?.counting_scores ?? 0, best: season.best_scores_count })}</p>
          <p className="border-t pt-2 text-xs text-gray-500">{t.board.ownHint}</p>
        </Card>
        {winners.length > 0 && honours}
      </>
    );
  }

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
                  <td className="px-3 py-2">{i + 1}</td>
                  <td>{r.full_name}<GreenJacket years={jackets.get(r.member_id)} label={t.board.jacket} /></td>
                  <td className="text-right text-gray-600">{r.counting_scores}/{season.best_scores_count}</td>
                  <td className="px-3 text-right font-bold">{r.total_points ?? 0}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>
      {winners.length > 0 && honours}
    </>
  );
}
