"use server";

import { revalidatePath } from "next/cache";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { getMemberSession, getSession } from "@/lib/session";
import { LOCALE_COOKIE } from "@/lib/i18n";
import type { ScorePart } from "@/lib/types";

// All checks that matter (who may do what, deadlines, amounts) are enforced
// by the database. These actions only pass the member's choices on.

function refresh() {
  revalidatePath("/", "layout");
}

export async function saveSignup(formData: FormData) {
  const { supabase, member } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const attending = formData.get("attending") === "yes";
  const pref = String(formData.get("tee_preference") ?? "none");
  const { error } = await supabase.from("signups").upsert({
    round_id: roundId,
    member_id: member.id,
    attending,
    tee_preference: attending && ["early", "late"].includes(pref) ? pref : "none",
  });
  if (error) throw new Error(error.message);
  refresh();
}

/** Sign up after the deadline. The database decides if there is room. */
export async function lateSignup(formData: FormData) {
  const { supabase } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const pref = String(formData.get("tee_preference") ?? "none");
  const { error } = await supabase.rpc("late_signup", {
    p_round: roundId,
    p_pref: ["early", "late"].includes(pref) ? pref : "none",
  });
  refresh();
  const outcome = !error ? "ok" : error.message === "full" ? "full" : error.message === "too_late" ? "too_late" : null;
  if (!outcome) throw new Error(error!.message);
  redirect(`/rounds/${roundId}?late=${outcome}#signup`);
}

export async function lateCancel(formData: FormData) {
  const { supabase } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const { error } = await supabase.rpc("late_cancel", { p_round: roundId });
  refresh();
  if (error && error.message !== "too_late") throw new Error(error.message);
  redirect(`/rounds/${roundId}?late=${error ? "cancel_too_late" : "cancelled"}#signup`);
}

export async function setCanSitOut(formData: FormData) {
  const { supabase } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const { error } = await supabase.rpc("set_can_sit_out", { p_round: roundId, p_value: formData.get("value") === "yes" });
  if (error) throw new Error(error.message);
  refresh();
  redirect(`/rounds/${roundId}#signup`);
}

export async function markPaid(formData: FormData) {
  const { supabase, member } = await getMemberSession();
  const kind = String(formData.get("kind")) as "round" | "annual";
  const seasonId = String(formData.get("season_id"));
  const roundId = kind === "round" ? String(formData.get("round_id")) : null;
  const paid = formData.get("paid") === "yes";

  let query = supabase.from("payments").select("id").eq("member_id", member.id).eq("kind", kind);
  query = roundId ? query.eq("round_id", roundId) : query.eq("season_id", seasonId);
  const { data: existing } = await query.maybeSingle();

  const marked_paid_at = paid ? new Date().toISOString() : null;
  const { error } = existing
    ? await supabase.from("payments").update({ marked_paid_at }).eq("id", existing.id)
    : await supabase.from("payments").insert({
        member_id: member.id,
        season_id: seasonId,
        round_id: roundId,
        kind,
        amount: 0, // the database fills in the correct amount
        marked_paid_at,
      });
  if (error) throw new Error(error.message);
  refresh();
}

export async function saveScore(formData: FormData) {
  const { supabase, member } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const part = String(formData.get("part")) as ScorePart;
  const raw = String(formData.get("points") ?? "").trim();
  const hcpRaw = String(formData.get("hcp") ?? "").replace(",", ".").trim();
  const hcp = hcpRaw === "" ? null : Number(hcpRaw);

  if (raw === "") {
    const { error } = await supabase
      .from("scores")
      .delete()
      .eq("round_id", roundId)
      .eq("member_id", member.id)
      .eq("part", part);
    if (error) throw new Error(error.message);
  } else {
    const points = Number(raw);
    if (!Number.isInteger(points) || points < 0 || points > 80) throw new Error("Invalid points");
    const { error } = await supabase
      .from("scores")
      .upsert(
        { round_id: roundId, member_id: member.id, part, points, hcp },
        { onConflict: "round_id,member_id,part" },
      );
    if (error) throw new Error(error.message);
  }
  if (hcp !== null && !Number.isNaN(hcp)) {
    await supabase.from("members").update({ hcp }).eq("id", member.id);
  }
  refresh();
}

/** The whole ball's scores at once (see FlightScores). */
export async function saveFlightScores(formData: FormData) {
  const { supabase } = await getMemberSession();
  const roundId = String(formData.get("round_id"));
  const members = String(formData.get("members") ?? "").split(",").filter(Boolean);
  const fields = String(formData.get("fields") ?? "").split(",").filter(Boolean) as ScorePart[];
  const teams = String(formData.get("teams") ?? "").split(",").filter(Boolean).map((x) => {
    const [team, ids] = x.split(":");
    return { team, ids: ids.split("+") };
  });
  const val = (k: string) => (formData.has(k) ? String(formData.get(k) ?? "").trim() : null);
  const hcp = (m: string) => val(`hcp:${m}`) ?? "";

  const entries: { member_id: string; part: ScorePart; points: string; hcp: string }[] = [];
  for (const m of members) {
    for (const part of fields) {
      const points = val(`pts:${m}:${part}`);
      if (points !== null) entries.push({ member_id: m, part, points, hcp: hcp(m) });
    }
  }
  for (const { team, ids } of teams) {
    const points = val(`team:${team}`);
    if (points !== null) for (const m of ids) entries.push({ member_id: m, part: "team", points, hcp: hcp(m) });
  }

  const bad = entries.some((e) => e.points !== "" && !/^\d{1,2}$/.test(e.points))
    || entries.some((e) => e.hcp !== "" && Number.isNaN(Number(e.hcp.replace(",", "."))));
  let outcome = "error";
  if (!bad) {
    const { data, error } = await supabase.rpc("submit_flight_scores", { p_round: roundId, p_entries: entries });
    if (!error) outcome = (data as number) > 0 ? "ok" : "none";
  }
  refresh();
  redirect(`/rounds/${roundId}?saved=${outcome}#score`);
}

export async function saveProfile(formData: FormData) {
  const { supabase, member } = await getMemberSession();
  const language = formData.get("language") === "sv" ? "sv" : "en";
  const name = String(formData.get("full_name") ?? "").trim();
  const hcpRaw = String(formData.get("hcp") ?? "").replace(",", ".").trim();
  const { error } = await supabase
    .from("members")
    .update({
      language,
      full_name: name || member.full_name,
      hcp: hcpRaw === "" ? null : Number(hcpRaw),
    })
    .eq("id", member.id);
  if (error) throw new Error(error.message);
  (await cookies()).set(LOCALE_COOKIE, language, { path: "/", maxAge: 60 * 60 * 24 * 365 });
  refresh();
}

export async function logout() {
  const { supabase } = await getSession();
  await supabase.auth.signOut();
  redirect("/login");
}

// ---------------------------------------------------------------- push notifications
/** Remember this device so reminders arrive as notifications. */
export async function savePushSubscription(sub: { endpoint: string; keys: { p256dh: string; auth: string } }, userAgent: string) {
  const { supabase } = await getMemberSession();
  const { error } = await supabase.rpc("save_push_subscription", {
    p_endpoint: sub.endpoint, p_p256dh: sub.keys.p256dh, p_auth: sub.keys.auth, p_user_agent: userAgent,
  });
  return { ok: !error };
}

/** Forget this device (notifications off). */
export async function removePushSubscription(endpoint: string) {
  const { supabase } = await getMemberSession();
  const { error } = await supabase.from("push_subscriptions").delete().eq("endpoint", endpoint);
  return { ok: !error };
}
