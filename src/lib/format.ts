import type { Locale } from "./i18n";
import type { GameFormat, Round, Season } from "./types";

export const TZ = "Europe/Stockholm";

const localeTag = (l: Locale) => (l === "sv" ? "sv-SE" : "en-GB");

/** "Sun 19 Apr" / "sön 19 apr" */
export function formatDate(date: string, locale: Locale, withYear = false) {
  return new Intl.DateTimeFormat(localeTag(locale), {
    weekday: "short",
    day: "numeric",
    month: "short",
    ...(withYear ? { year: "numeric" } : {}),
    timeZone: "UTC",
  }).format(new Date(date + "T00:00:00Z"));
}

/** "Thu 16 Apr 20:00" */
export function formatDateTime(iso: string, locale: Locale) {
  return new Intl.DateTimeFormat(localeTag(locale), {
    weekday: "short",
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    timeZone: TZ,
  }).format(new Date(iso));
}

export const formatTime = (t: string | null | undefined) => (t ? t.slice(0, 5) : "");

/** Today's date in Sweden as YYYY-MM-DD */
export function todayInSweden() {
  return new Intl.DateTimeFormat("sv-SE", { timeZone: TZ }).format(new Date());
}

export function roundTitle(round: Round, locale: Locale) {
  const custom = locale === "sv" ? round.title_sv : round.title_en;
  return custom || formatName(round.game_formats, locale) || "";
}

export const formatName = (f: GameFormat | null | undefined, locale: Locale) =>
  f ? (locale === "sv" ? f.name_sv : f.name_en) : "";

export const formatRules = (f: GameFormat | null | undefined, locale: Locale) =>
  f ? (locale === "sv" ? f.rules_sv : f.rules_en) : "";

export const roundFee = (round: Round, season: Season) => round.fee ?? season.round_fee;

export const roundStart = (round: Round, season: Season) =>
  formatTime(round.start_time ?? season.first_tee_time);

/** Swish message: "Shaggers 19/4" */
export function swishMessageForRound(round: Round) {
  const d = new Date(round.play_date + "T00:00:00Z");
  return `Shaggers ${d.getUTCDate()}/${d.getUTCMonth() + 1}`;
}
