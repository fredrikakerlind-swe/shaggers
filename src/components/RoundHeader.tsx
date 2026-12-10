import type { Locale } from "@/lib/i18n";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import { formatDate, formatName, roundStart, roundTitle } from "@/lib/format";
import type { Round, Season } from "@/lib/types";
import { Badge } from "./Card";

export function RoundHeader({ round, season, t, locale }: { round: Round; season: Season; t: Dict; locale: Locale }) {
  const title = roundTitle(round, locale);
  const formatLabel = formatName(round.game_formats, locale);
  return (
    <div>
      <p className="text-sm font-medium text-green-800 capitalize">{formatDate(round.play_date, locale)}</p>
      <h2 className="text-xl font-bold">{title}</h2>
      <div className="mt-1 flex flex-wrap gap-1">
        {round.cancelled && <Badge tone="red">{t.common.cancelled}</Badge>}
        {round.kind === "social" ? (
          <Badge>{t.round.social}</Badge>
        ) : (
          <>
            <Badge>{fmt(t.common.holes, { n: round.holes ?? 9 })}</Badge>
            <Badge>{fmt(t.common.start, { time: roundStart(round, season) })}</Badge>
            {formatLabel && formatLabel !== title && <Badge tone="green">{formatLabel}</Badge>}
            {round.game_formats?.scoring === "team" && <Badge tone="green">{t.round.team}</Badge>}
          </>
        )}
      </div>
    </div>
  );
}
