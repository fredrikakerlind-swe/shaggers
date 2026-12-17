import nodemailer, { type Transporter } from "nodemailer";
import * as webpush from "web-push";
import { SUPABASE_KEY, SUPABASE_URL } from "@/lib/supabase/env";
import { emailHtml, messageText, type DueMessage } from "@/lib/notify/messages";

export const dynamic = "force-dynamic";
export const maxDuration = 60;

/**
 * Sends the reminders and notifications that are due.
 *
 * Called every 15 minutes by the database itself (pg_cron, see the migration
 * 20261219000000_reminders_cash_prizes.sql) and by the admin app's
 * "Run now" / "Send test" buttons. The caller must send the secret job key in
 * the header x-job-key; the database checks it, so nobody else can trigger
 * messages.
 *
 * For each message: push to every device the member turned notifications on
 * for. If the member has no working device, an e-mail instead. Everything
 * sent is logged in the database, so nobody gets the same message twice.
 *
 * ?test=<member id> sends one test message to that member only.
 */
export async function POST(request: Request) {
  const key = request.headers.get("x-job-key") ?? "";
  if (!key) return Response.json({ ok: false, error: "unauthorized" }, { status: 401 });

  const config = await rpc<Config>("job_config", { p_key: key });
  if (!config.ok) return Response.json({ ok: false, error: config.error }, { status: config.status === 401 || config.status === 403 ? 401 : 502 });
  const cfg = config.data;

  // Push keys: made once, then kept in the database
  if (!cfg.vapid_public || !cfg.vapid_private) {
    const keys = webpush.generateVAPIDKeys();
    const stored = await rpc<{ vapid_public: string; vapid_private: string }>("store_vapid_keys", {
      p_key: key, p_public: keys.publicKey, p_private: keys.privateKey,
    });
    if (stored.ok) Object.assign(cfg, stored.data);
  }
  // ?init=1: only make sure the push keys exist (the admin page does this once)
  if (new URL(request.url).searchParams.get("init")) {
    return Response.json({ ok: true, push_keys: Boolean(cfg.vapid_public) });
  }
  const appUrl = (cfg.member_app_url ?? new URL(request.url).origin).replace(/\/+$/, "");
  const sender = new Sender(cfg, key, appUrl);

  const test = new URL(request.url).searchParams.get("test");
  let due: DueMessage[];
  if (test) {
    const r = await rpc<DueMessage | null>("job_recipient", { p_key: key, p_member: test });
    if (!r.ok || !r.data) return Response.json({ ok: false, error: "member not found" }, { status: 404 });
    due = [{ ...r.data, kind: "test", ref: `test@${Date.now()}`, round_id: null, play_date: null, title_en: null,
             title_sv: null, signup_closes_at: null, tee_time: null, ball: null, amount: null }];
  } else {
    const r = await rpc<DueMessage[]>("jobs_due", { p_key: key });
    if (!r.ok) return Response.json({ ok: false, error: r.error }, { status: 502 });
    due = r.data;
  }

  const results: SendResult[] = [];
  for (const m of due) results.push(await sender.send(m));

  if (results.length) {
    await rpc("log_sent", { p_key: key, p_entries: results.map(({ kind, ref, round_id, member_id, channel, detail }) => ({ kind, ref, round_id, member_id, channel, detail })) });
  }
  const count = (c: string) => results.filter((r) => r.channel === c).length;
  return Response.json({ ok: true, push: count("push"), email: count("email"), failed: count("failed"), results: test ? results : undefined });
}

type Config = {
  vapid_public: string | null; vapid_private: string | null;
  smtp_host: string; smtp_port: number; smtp_user: string | null; smtp_pass: string | null; smtp_from: string | null;
  member_app_url: string | null; swish_number: string | null;
};

type SendResult = {
  kind: string; ref: string; round_id: string | null; member_id: string; name: string;
  channel: "push" | "email" | "failed"; detail: string | null;
};

class Sender {
  private mailer: Transporter | null = null;
  private pushReady = false;
  constructor(private cfg: Config, private key: string, private appUrl: string) {
    if (cfg.vapid_public && cfg.vapid_private) {
      // The push services want a contact: the sender's e-mail, otherwise the app's address
      const contact = cfg.smtp_user?.includes("@") ? `mailto:${cfg.smtp_user}` : appUrl;
      try {
        webpush.setVapidDetails(contact, cfg.vapid_public, cfg.vapid_private);
        this.pushReady = true;
      } catch (e) {
        console.error("push keys are not valid – sending e-mail only", e);
      }
    }
    if (cfg.smtp_user && cfg.smtp_pass) {
      this.mailer = nodemailer.createTransport({
        host: cfg.smtp_host, port: cfg.smtp_port, secure: cfg.smtp_port === 465,
        auth: { user: cfg.smtp_user, pass: cfg.smtp_pass },
      });
    }
  }

  async send(m: DueMessage): Promise<SendResult> {
    const text = messageText(m, this.cfg.swish_number);
    const base = { kind: m.kind, ref: m.ref, round_id: m.round_id, member_id: m.member_id, name: m.full_name };
    const problems: string[] = [];

    // 1. Push to every device
    let pushed = 0;
    if (this.pushReady) {
      const payload = JSON.stringify({ ...text, url: this.appUrl + text.url, tag: `${m.kind}-${m.round_id ?? ""}` });
      for (const s of m.subscriptions ?? []) {
        try {
          await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 60 * 60 * 12 });
          pushed++;
        } catch (e) {
          const status = (e as { statusCode?: number }).statusCode;
          if (status === 404 || status === 410) {
            // The phone removed the app or turned notifications off: forget the device
            await rpc("remove_push_subscription", { p_key: this.key, p_endpoint: s.endpoint });
          } else {
            problems.push(`push ${status ?? (e as Error).message}`);
          }
        }
      }
    }
    if (pushed > 0) return { ...base, channel: "push", detail: `${pushed} device(s)` };

    // 2. Otherwise e-mail
    if (!m.email) return { ...base, channel: "failed", detail: [...problems, "no e-mail address"].join("; ") };
    if (!this.mailer) return { ...base, channel: "failed", detail: [...problems, "e-mail is not set up"].join("; ") };
    try {
      await this.mailer.sendMail({
        from: this.cfg.smtp_from || this.cfg.smtp_user!,
        to: m.email,
        subject: `Shaggers – ${text.title}`,
        text: `${text.body}\n\n${this.appUrl}${text.url}`,
        html: emailHtml(text, this.appUrl, m.language),
      });
      return { ...base, channel: "email", detail: problems.join("; ") || null };
    } catch (e) {
      return { ...base, channel: "failed", detail: [...problems, `e-mail: ${(e as Error).message}`].join("; ") };
    }
  }
}

type RpcResult<T> = { ok: true; data: T } | { ok: false; status: number; error: string };

/** Calls a database function without a login (the functions check the job key). Never throws. */
async function rpc<T = unknown>(name: string, args: Record<string, unknown>): Promise<RpcResult<T>> {
  try {
    const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, "Content-Type": "application/json" },
      body: JSON.stringify(args),
      cache: "no-store",
    });
    const body = await res.text();
    if (!res.ok) {
      console.error(name, "failed", res.status, body);
      const wrongKey = body.includes("wrong job key");
      return { ok: false, status: wrongKey ? 401 : res.status, error: wrongKey ? "unauthorized" : `database error ${res.status}` };
    }
    return { ok: true, data: (body ? JSON.parse(body) : null) as T };
  } catch (e) {
    console.error(name, "failed", e);
    return { ok: false, status: 502, error: "database unreachable" };
  }
}
