import { saveScore } from "@/app/(app)/actions";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import type { GameFormat, Round, ScorePart } from "@/lib/types";
import { Badge } from "./Card";
import { SubmitButton } from "./SubmitButton";

type Score = { part: ScorePart; points: number; penalty: number; hcp: number | null; status: "submitted" | "confirmed" };

/** Which score fields a round has, based on holes and format. */
export function scoreParts(round: Round, format: GameFormat | null | undefined, t: Dict) {
  const parts: { part: ScorePart; label: string }[] = [];
  const team = format?.scoring === "team";
  const own = !format || format.individual_scores;
  if (team) parts.push({ part: "team", label: t.score.team });
  if (own) parts.push({ part: "front9", label: round.holes === 18 ? t.score.front18 : t.score.front9 });
  parts.push({ part: "back9", label: round.holes === 18 ? t.score.back18 : t.score.back9 });
  return parts;
}

export function ScoreBox({ round, scores, memberHcp, t }: { round: Round; scores: Score[]; memberHcp: number | null; t: Dict }) {
  const format = round.game_formats;
  const parts = scoreParts(round, format, t);
  const explain = [
    round.holes === 18 ? t.score.explain18 : t.score.explainBack9,
    format?.scoring === "team" ? (format.individual_scores ? t.score.explainTeam : t.score.explainTeamOnly) : null,
  ].filter(Boolean);

  return (
    <div className="space-y-3">
      <h3 className="font-semibold">{t.score.title}</h3>
      {parts.map(({ part, label }) => {
        const s = scores.find((x) => x.part === part);
        const locked = s?.status === "confirmed";
        return (
          <form key={part} action={saveScore} className="rounded-xl border border-gray-200 p-3">
            <input type="hidden" name="round_id" value={round.id} />
            <input type="hidden" name="part" value={part} />
            <div className="mb-2 flex items-center justify-between gap-2">
              <span className="font-medium">{label}</span>
              {s && (
                <span className="flex gap-1">
                  {s.penalty > 0 && <Badge tone="red">{fmt(t.score.penalty, { n: s.penalty })}</Badge>}
                  <Badge tone={locked ? "green" : "amber"}>{locked ? t.score.confirmed : t.score.submitted}</Badge>
                </span>
              )}
            </div>
            {locked ? (
              <p className="text-2xl font-bold">
                {s!.points - s!.penalty} <span className="text-sm font-normal text-gray-500">{t.common.points}</span>
              </p>
            ) : (
              <div className="flex items-end gap-2">
                <label className="flex-1 text-xs text-gray-600">
                  {t.score.stableford}
                  <input name="points" type="number" inputMode="numeric" min={0} max={80} defaultValue={s?.points ?? ""}
                    className="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-lg text-black" />
                </label>
                <label className="w-24 text-xs text-gray-600">
                  {t.common.hcp}
                  <input name="hcp" type="text" inputMode="decimal" defaultValue={s?.hcp ?? memberHcp ?? ""}
                    className="mt-1 w-full rounded-lg border border-gray-300 px-3 py-2 text-lg text-black" />
                </label>
                <SubmitButton className="!py-2">{t.common.save}</SubmitButton>
              </div>
            )}
          </form>
        );
      })}
      {explain.map((e) => (
        <p key={e} className="text-xs text-gray-500">{e}</p>
      ))}
    </div>
  );
}
