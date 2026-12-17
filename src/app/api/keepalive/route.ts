import { SUPABASE_KEY, SUPABASE_URL } from "@/lib/supabase/env";

// Always run on request, never cached
export const dynamic = "force-dynamic";

/**
 * Called once a day by Vercel Cron (see vercel.json), all year round, early
 * in the morning.
 *  1. Makes a small write in the database so that Supabase never pauses the
 *     project for inactivity, not even in the off-season.
 *  2. Draws the start list for every round whose sign-up has closed (Thursday
 *     20:00), so the draw is ready for the admin on Friday morning.
 *
 * If the environment variable CRON_SECRET is set in Vercel, Vercel sends it
 * automatically and other callers are refused.
 */
export async function GET(request: Request) {
  const secret = process.env.CRON_SECRET;
  if (secret && request.headers.get("authorization") !== `Bearer ${secret}`) {
    return Response.json({ ok: false, error: "unauthorized" }, { status: 401 });
  }

  try {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/keepalive`, {
      method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, "Content-Type": "application/json" },
      body: "{}",
      cache: "no-store",
    });
    const body = await res.text();
    if (!res.ok) {
      console.error("keepalive failed", res.status, body);
      return Response.json({ ok: false, status: res.status }, { status: 502 });
    }
    const drawn = await rpc("auto_draw_due_rounds");
    return Response.json({ ok: true, pinged_at: JSON.parse(body), rounds_drawn: drawn });
  } catch (e) {
    console.error("keepalive failed", e);
    return Response.json({ ok: false, error: "database unreachable" }, { status: 502 });
  }
}

/** Calls a database function. Returns its result, or an error text (never throws). */
async function rpc(name: string): Promise<unknown> {
  try {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, "Content-Type": "application/json" },
      body: "{}",
      cache: "no-store",
    });
    const body = await res.text();
    if (!res.ok) {
      console.error(name, "failed", res.status, body);
      return `error ${res.status}`;
    }
    return JSON.parse(body);
  } catch (e) {
    console.error(name, "failed", e);
    return "error";
  }
}
