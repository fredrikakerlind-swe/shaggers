import { cache } from "react";
import { redirect } from "next/navigation";
import { createClient } from "./supabase/server";
import { getDict, getLocale, type Locale } from "./i18n";
import type { Member, Season } from "./types";

/**
 * Everything a logged-in page needs. Cached per request.
 * Redirects to /login if nobody is logged in.
 */
export const getSession = cache(async () => {
  const supabase = await createClient();
  const { data: claimsData } = await supabase.auth.getClaims();
  const claims = claimsData?.claims;
  if (!claims) redirect("/login");

  const { data: member } = await supabase
    .from("members")
    .select("id, user_id, full_name, language, hcp, is_admin, active")
    .eq("user_id", claims.sub)
    .maybeSingle<Member>();

  const locale: Locale = member?.language ?? (await getLocale());
  return {
    supabase,
    email: (claims.email as string | undefined) ?? "",
    member,
    locale,
    t: getDict(locale),
  };
});

/** Like getSession, but the user must also be a member. */
export const getMemberSession = cache(async () => {
  const s = await getSession();
  if (!s.member) redirect("/not-member");
  return { ...s, member: s.member };
});

export const getCurrentSeason = cache(async (): Promise<Season | null> => {
  const { supabase } = await getSession();
  const { data } = await supabase
    .from("seasons")
    .select("*")
    .order("is_current", { ascending: false })
    .order("year", { ascending: false })
    .limit(1)
    .maybeSingle<Season>();
  return data;
});

export const getSettings = cache(async () => {
  const { supabase } = await getSession();
  const { data } = await supabase
    .from("app_settings")
    .select("swish_number, swish_payee_name")
    .maybeSingle<{ swish_number: string | null; swish_payee_name: string | null }>();
  return data ?? { swish_number: null, swish_payee_name: null };
});

/** All Green Jacket winners, newest first. */
export const getGreenJackets = cache(async () => {
  const { supabase } = await getSession();
  const { data } = await supabase.from("green_jackets").select("year, member_id, winner_name").order("year", { ascending: false });
  return (data ?? []) as { year: number; member_id: string | null; winner_name: string }[];
});

export const ROUND_SELECT = "*, game_formats(*)";
