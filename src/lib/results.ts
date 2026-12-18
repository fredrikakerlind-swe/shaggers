import type { Round, ScorePart } from "./types";

/** A confirmed score with the player's name (what members can read). */
export type ResultScore = {
  member_id: string;
  part: ScorePart;
  points: number;
  penalty: number;
  net_points: number;
  hcp: number | null;
  members?: { full_name: string; is_guest?: boolean } | null;
};

export type ResultLine = {
  /** One player, or the two players of a team */
  ids: string[];
  names: string[];
  points: number;
  penalty: number;
  hcp: number | null;
};

/**
 * The day's result, best first (ties: lowest handicap). Same rule as the
 * database: front 9; on 18-hole days front + back 9; in formats without an
 * individual score the team score, with team mates on one line.
 * teamOf(member) gives a key that is the same for team mates (ball + team).
 */
export function dayResults(round: Round, scores: ResultScore[], teamOf: (memberId: string) => string | null): ResultLine[] {
  const format = round.game_formats;
  const teamOnly = Boolean(format && !format.individual_scores);
  const byMember = new Map<string, ResultLine & { halves: number }>();

  for (const s of scores) {
    const counts = teamOnly ? s.part === "team" : round.holes === 18 ? s.part !== "team" : s.part === "front9";
    if (!counts) continue;
    const cur = byMember.get(s.member_id) ?? {
      ids: [s.member_id], names: [s.members?.full_name ?? "?"], points: 0, penalty: 0, hcp: s.hcp, halves: 0,
    };
    cur.points += s.net_points;
    cur.penalty += s.penalty;
    cur.hcp = cur.hcp ?? s.hcp;
    cur.halves += 1;
    byMember.set(s.member_id, cur);
  }

  let lines: ResultLine[] = [...byMember.values()].filter((l) => teamOnly || round.holes !== 18 || l.halves === 2);

  if (teamOnly) {
    // Team mates with the same team score share one line
    const teams = new Map<string, ResultLine>();
    const single: ResultLine[] = [];
    for (const l of lines) {
      const key = teamOf(l.ids[0]);
      if (!key) { single.push(l); continue; }
      const k = `${key}|${l.points + l.penalty}`;
      const t = teams.get(k);
      if (!t) teams.set(k, { ...l });
      else {
        t.ids.push(...l.ids);
        t.names.push(...l.names);
        t.points = Math.min(t.points, l.points); // a deduction for one player shows on the team line
        t.penalty += l.penalty;
        t.hcp = t.hcp === null || l.hcp === null ? (t.hcp ?? l.hcp) : Math.min(t.hcp, l.hcp);
      }
    }
    lines = [...teams.values(), ...single];
  }

  return lines
    .map(({ ids, names, points, penalty, hcp }) => ({ ids, names, points, penalty, hcp }))
    .sort((a, b) => b.points - a.points || (a.hcp ?? 99) - (b.hcp ?? 99) || a.names[0].localeCompare(b.names[0]));
}
