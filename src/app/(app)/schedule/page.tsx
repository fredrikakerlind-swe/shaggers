import Link from "next/link";
import { Badge } from "@/components/Card";
import { formatDate, formatName, roundStart, roundTitle, todayInSweden } from "@/lib/format";
import { fmt } from "@/lib/i18n";
import { getMySeasonData } from "@/lib/queries";
import { getCurrentSeason, getMemberSession, ROUND_SELECT } from "@/lib/session";
import type { Round } from "@/lib/types";

export default async function SchedulePage() {
  const { supabase, t, locale } = await getMemberSession();
  const season = await getCurrentSeason();
  if (!season) return null;
  const [{ data }, { signups }] = await Promise.all([
    supabase.from("rounds").select(ROUND_SELECT).eq("season_id", season.id).order("play_date"),
    getMySeasonData(season.id),
  ]);
  const rounds = (data ?? []) as Round[];
  const today = todayInSweden();

  return (
    <>
      <h1 className="text-2xl font-bold">{t.nav.schedule} {season.year}</h1>
      <ul className="space-y-2">
        {rounds.map((r) => {
          const s = signups.find((x) => x.round_id === r.id);
          const past = r.play_date < today;
          const title = roundTitle(r, locale);
          const formatLabel = formatName(r.game_formats, locale);
          return (
            <li key={r.id}>
              <Link
                href={`/rounds/${r.id}`}
                className={`flex items-center gap-3 rounded-xl bg-white p-3 ring-1 ring-black/5 ${past ? "opacity-60" : ""}`}
              >
                <div className="w-14 shrink-0 text-center text-sm font-semibold capitalize text-green-800">
                  {formatDate(r.play_date, locale)}
                </div>
                <div className="min-w-0 flex-1">
                  <p className={`truncate font-medium ${r.cancelled ? "line-through" : ""}`}>{title}</p>
                  <p className="truncate text-xs text-gray-500">
                    {r.kind === "social"
                      ? t.round.social
                      : `${fmt(t.common.holes, { n: r.holes ?? 9 })} · ${roundStart(r, season)}${formatLabel && formatLabel !== title ? ` · ${formatLabel}` : ""}`}
                  </p>
                </div>
                {r.cancelled ? (
                  <Badge tone="red">{t.common.cancelled}</Badge>
                ) : s ? (
                  s.attending ? <Badge tone="green">✓</Badge> : <Badge>✗</Badge>
                ) : null}
              </Link>
            </li>
          );
        })}
      </ul>
    </>
  );
}
