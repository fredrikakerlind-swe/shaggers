import { getMemberSession } from "./session";
import type { Payment, Signup } from "./types";

/** The logged-in member's sign-ups, payments and scores for a season. */
export async function getMySeasonData(seasonId: string) {
  const { supabase, member } = await getMemberSession();
  const [signups, payments, scores] = await Promise.all([
    supabase.from("signups").select("round_id, member_id, attending, tee_preference, can_sit_out, sat_out, cancelled_late, rounds!inner(season_id)")
      .eq("member_id", member.id).eq("rounds.season_id", seasonId),
    supabase.from("payments").select("*").eq("member_id", member.id).eq("season_id", seasonId),
    supabase.from("score_details").select("*").eq("member_id", member.id).eq("season_id", seasonId),
  ]);
  return {
    signups: (signups.data ?? []) as unknown as Signup[],
    payments: (payments.data ?? []) as Payment[],
    scores: (scores.data ?? []) as import("./types").ScoreDetail[],
  };
}
