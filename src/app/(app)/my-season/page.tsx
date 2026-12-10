import { Badge, Card } from "@/components/Card";
import { formatDate } from "@/lib/format";
import { fmt } from "@/lib/i18n";
import { getMySeasonData } from "@/lib/queries";
import { getCurrentSeason, getMemberSession } from "@/lib/session";

export default async function MySeasonPage() {
  const { t, locale } = await getMemberSession();
  const season = await getCurrentSeason();
  if (!season) return null;
  const { scores } = await getMySeasonData(season.id);
  const n = season.best_scores_count;

  const sorted = [...scores].sort((a, b) => b.play_date.localeCompare(a.play_date) || a.part.localeCompare(b.part));
  const confirmed = scores.filter((s) => s.status === "confirmed");
  const total = scores.filter((s) => s.counting).reduce((sum, s) => sum + s.net_points, 0);
  const partLabel = (p: string, holes: number | null) =>
    p === "team" ? t.score.team : p === "front9" ? (holes === 18 ? t.score.front18 : t.score.front9) : holes === 18 ? t.score.back18 : t.score.back9.replace(/\s*\(.*\)/, "");

  return (
    <>
      <h1 className="text-2xl font-bold">{fmt(t.season.title, { year: season.year })}</h1>
      <Card className="text-center">
        <p className="text-sm text-gray-600">{t.season.total}</p>
        <p className="text-5xl font-bold text-green-800">{total}</p>
        <p className="mt-1 text-sm text-gray-600">{fmt(t.season.best, { n })} · {fmt(t.season.scores, { n: confirmed.length })}</p>
        {confirmed.length < n && <p className="mt-2 text-sm text-amber-700">{fmt(t.season.logMore, { n })}</p>}
      </Card>

      <Card>
        {sorted.length === 0 ? (
          <p className="text-gray-500">{t.common.none}</p>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs text-gray-500">
                <th className="py-1">{t.season.date}</th>
                <th>{t.season.part}</th>
                <th className="text-right">{t.common.pts}</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              {sorted.map((s) => (
                <tr key={s.id} className={`border-t ${s.counting ? "bg-green-50 font-semibold" : ""}`}>
                  <td className="py-2 capitalize">{formatDate(s.play_date, locale)}</td>
                  <td>{partLabel(s.part, s.holes)}</td>
                  <td className="text-right">
                    {s.net_points}
                    {s.penalty > 0 && <span className="text-xs font-normal text-red-700"> (−{s.penalty})</span>}
                  </td>
                  <td className="pl-2 text-right">
                    {s.status === "submitted" ? <Badge tone="amber">{t.season.pending}</Badge> : s.counting ? <Badge tone="green">{t.season.counts}</Badge> : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>
    </>
  );
}
