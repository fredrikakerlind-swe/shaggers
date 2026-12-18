import { saveFlightScores } from "@/app/(app)/actions";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import type { Round, ScorePart } from "@/lib/types";
import { Badge } from "./Card";
import { scoreParts } from "./ScoreBox";
import { SubmitButton } from "./SubmitButton";

/** One player in my ball, as flight_scores() returns it. */
export type FlightPlayer = {
  member_id: string;
  full_name: string;
  is_me: boolean;
  first: boolean;
  team: "A" | "B" | null;
  last_hcp: number | null;
  scores: { part: ScorePart; points: number; hcp: number | null; status: "submitted" | "confirmed"; penalty: number; by: string | null }[];
};

const input = "w-full rounded-lg border border-gray-300 px-2 py-2 text-center text-lg text-black disabled:bg-gray-100 disabled:text-gray-500";

/**
 * After the round: one form for the whole ball. Points per player (and per
 * team in team formats) plus the handicap Golf Gamebook shows.
 */
export function FlightScores({ round, players, t, saved }: { round: Round; players: FlightPlayer[]; t: Dict; saved?: string }) {
  const format = round.game_formats;
  const parts = scoreParts(round, format, t);
  const teamPart = parts.some((p) => p.part === "team");
  const ownParts = parts.filter((p) => p.part !== "team");
  // Team score: one field per team when the start list has teams, else per player
  const teams = teamPart && players.every((p) => p.team) ? (["A", "B"] as const).filter((x) => players.some((p) => p.team === x)) : [];
  const perPlayerTeam = teamPart && teams.length === 0;
  const fields = [...(perPlayerTeam ? [{ part: "team" as ScorePart, label: t.flight.teamPoints }] : []), ...ownParts];
  const score = (p: FlightPlayer, part: ScorePart) => p.scores.find((s) => s.part === part);
  const closed = Boolean(round.results_published_at);

  return (
    <form action={saveFlightScores} className="space-y-3">
      <input type="hidden" name="round_id" value={round.id} />
      <input type="hidden" name="members" value={players.map((p) => p.member_id).join(",")} />
      <input type="hidden" name="fields" value={fields.map((f) => f.part).join(",")} />
      <input type="hidden" name="teams" value={teams.map((x) => `${x}:${players.filter((p) => p.team === x).map((p) => p.member_id).join("+")}`).join(",")} />
      <h3 className="font-semibold">{t.flight.title}</h3>
      <p className="text-sm text-gray-600">{t.flight.intro}</p>
      {saved === "ok" && <p className="rounded-lg bg-green-50 p-2 text-sm text-green-900">{t.flight.saved}</p>}
      {saved === "none" && <p className="rounded-lg bg-gray-50 p-2 text-sm">{t.flight.savedNone}</p>}
      {saved === "error" && <p className="rounded-lg bg-red-50 p-2 text-sm text-red-800">{t.flight.error}</p>}

      {teams.map((x) => {
        const mates = players.filter((p) => p.team === x);
        const s = score(mates[0], "team");
        const locked = mates.every((p) => score(p, "team")?.status === "confirmed");
        return (
          <div key={x} className="rounded-xl border border-gray-200 p-3">
            <div className="flex items-end gap-3">
              <div className="min-w-0 flex-1">
                <p className="text-xs font-semibold uppercase text-green-800">{fmt(t.flight.team, { team: x })}</p>
                <p className="font-medium">{mates.map((p) => p.full_name).join(" & ")}</p>
              </div>
              <label className="w-24 text-xs text-gray-600">
                {t.flight.teamPoints}
                <input name={`team:${x}`} type="number" inputMode="numeric" min={0} max={80} defaultValue={s?.points ?? ""} disabled={locked || closed} className={`mt-1 ${input}`} />
              </label>
            </div>
          </div>
        );
      })}

      <ul className="space-y-2">
        {players.map((p) => {
          const hcp = p.scores.find((s) => s.hcp !== null)?.hcp ?? p.last_hcp;
          const own = fields.map((f) => score(p, f.part)).filter(Boolean);
          const locked = own.length > 0 && own.every((s) => s!.status === "confirmed")
            && (!teams.length || score(p, "team")?.status === "confirmed");
          const by = p.scores.find((s) => s.by && s.status === "submitted")?.by;
          const penalty = p.scores.reduce((n, s) => n + s.penalty, 0);
          return (
            <li key={p.member_id} className="rounded-xl border border-gray-200 p-3">
              <div className="mb-2 flex flex-wrap items-center gap-x-2 gap-y-1">
                <span className="font-medium">{p.full_name}</span>
                {p.is_me && <Badge>{t.flight.me}</Badge>}
                {p.first && <Badge tone="green">{t.flight.first}</Badge>}
                {p.team && teams.length > 0 && <span className="text-xs text-gray-500">{fmt(t.flight.team, { team: p.team })}</span>}
                <span className="ml-auto flex gap-1">
                  {penalty > 0 && <Badge tone="red">{fmt(t.results.late, { n: penalty })}</Badge>}
                  {locked ? <Badge tone="green">{t.flight.confirmed}</Badge>
                    : by ? <Badge tone="amber">{fmt(t.flight.by, { name: by })}</Badge> : null}
                </span>
              </div>
              <div className="flex items-end gap-2">
                {fields.map((f) => {
                  const s = score(p, f.part);
                  return (
                    <label key={f.part} className="min-w-0 flex-1 text-xs text-gray-600">
                      <span className="block truncate">{f.label}</span>
                      <input name={`pts:${p.member_id}:${f.part}`} type="number" inputMode="numeric" min={0} max={80}
                        defaultValue={s?.points ?? ""} disabled={closed || s?.status === "confirmed"} className={`mt-1 ${input}`} />
                    </label>
                  );
                })}
                <label className="w-20 shrink-0 text-xs text-gray-600">
                  {t.flight.hcp}
                  <input name={`hcp:${p.member_id}`} type="text" inputMode="decimal" defaultValue={hcp ?? ""} disabled={locked || closed} className={`mt-1 ${input}`} />
                </label>
              </div>
            </li>
          );
        })}
      </ul>
      <p className="text-xs text-gray-500">{t.flight.hcpHint}</p>
      {!closed && <SubmitButton className="w-full">{t.flight.save}</SubmitButton>}
      {[round.holes === 18 ? t.score.explain18 : t.score.explainBack9,
        format?.scoring === "team" ? (format.individual_scores ? t.score.explainTeam : t.score.explainTeamOnly) : null]
        .filter(Boolean).map((e) => <p key={e} className="text-xs text-gray-500">{e}</p>)}
    </form>
  );
}
