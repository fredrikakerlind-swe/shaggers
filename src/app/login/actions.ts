"use server";

import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

export type CodeResult = { ok: true } | { ok: false; reason: "invalid" | "too_soon" | "error" };

/** Sends a 6-digit login code by e-mail. */
export async function sendCode(email: string): Promise<CodeResult> {
  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithOtp({ email: email.trim().toLowerCase() });
  if (!error) return { ok: true };
  return { ok: false, reason: error.status === 429 ? "too_soon" : "error" };
}

/**
 * Checks the code on the server. The login is then saved in a cookie that the
 * server sets (not the browser), which Safari keeps for more than a year.
 */
export async function verifyCode(email: string, code: string): Promise<CodeResult> {
  const supabase = await createClient();
  const { error } = await supabase.auth.verifyOtp({
    email: email.trim().toLowerCase(),
    token: code.replace(/\D/g, ""),
    type: "email",
  });
  if (error) return { ok: false, reason: error.status === 429 ? "too_soon" : "invalid" };
  redirect("/");
}
