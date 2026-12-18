import { formatTime } from "./format";
import type { Round, Season } from "./types";

/** One row in the start list (one player in one ball). */
export type StartlistRow = {
  member_id: string;
  group_no: number;
  position: number;
  team: "A" | "B" | null;
  members?: { full_name: string; is_guest?: boolean } | null;
};

export type TeeGroup<R extends StartlistRow = StartlistRow> = {
  /** group_no in the database (may have gaps after the admin moves players) */
  groupNo: number;
  /** 1, 2, 3 ... as shown to people */
  number: number;
  /** Tee time, e.g. "14:20" */
  time: string;
  players: R[];
};

function addMinutes(hhmm: string, minutes: number) {
  const [h, m] = hhmm.split(":").map(Number);
  const total = h * 60 + m + minutes;
  return `${String(Math.floor(total / 60) % 24).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}

/**
 * Groups the start list into balls with tee times. The first ball tees off at
 * the round's start time, the next one interval later, and so on.
 */
export function teeGroups<R extends StartlistRow>(rows: R[], round: Round, season: Season): TeeGroup<R>[] {
  const start = formatTime(round.start_time ?? season.first_tee_time);
  const groupNos = [...new Set(rows.map((r) => r.group_no))].sort((a, b) => a - b);
  return groupNos.map((groupNo, i) => ({
    groupNo,
    number: i + 1,
    time: addMinutes(start, i * season.tee_interval_minutes),
    players: rows
      .filter((r) => r.group_no === groupNo)
      .sort((a, b) => (a.team ?? "").localeCompare(b.team ?? "") || a.position - b.position),
  }));
}

export const STARTLIST_SELECT = "member_id, group_no, position, team, members(full_name, is_guest)";

/** Adds "(guest)" after the name of guest players (they play for the pot only). */
export function labelGuests<R extends { members?: { full_name: string; is_guest?: boolean } | null }>(rows: R[], label: string): R[] {
  return rows.map((r) => (r.members?.is_guest ? { ...r, members: { ...r.members, full_name: `${r.members.full_name} (${label})` } } : r));
}
