import { formatDate, formatDateTime, formatTime } from "@/lib/format";
import type { Locale } from "@/lib/i18n";

/** One message the database says is due (a row from jobs_due). */
export type DueMessage = {
  kind: "signup1" | "signup2" | "swish" | "annual" | "startlist" | "startlist_change" | "score_check" | "results" | "late_cancel" | "need_player" | "sat_out" | "test";
  ref: string;
  round_id: string | null;
  member_id: string;
  full_name: string;
  language: Locale;
  email: string | null;
  subscriptions: { endpoint: string; p256dh: string; auth: string }[];
  play_date: string | null;
  title_en: string | null;
  title_sv: string | null;
  signup_closes_at: string | null;
  tee_time: string | null;
  ball: number | null;
  amount: number | null;
  /** score_check: who logged the score. results: the winner(s). */
  extra?: string | null;
};

export type Text = { title: string; body: string; url: string };

const firstName = (name: string) => name.split(" ")[0];

/** The text of a message, in the member's language. Short enough for a lock screen. */
export function messageText(m: DueMessage, swishNumber: string | null): Text {
  const sv = m.language === "sv";
  const day = m.play_date ? formatDate(m.play_date, m.language) : "";
  const title = (sv ? m.title_sv : m.title_en) ?? "";
  const round = [day, title].filter(Boolean).join(" · ");
  const deadline = m.signup_closes_at ? formatDateTime(m.signup_closes_at, m.language) : "";
  const roundUrl = m.round_id ? `/rounds/${m.round_id}` : "/";
  const tee = formatTime(m.tee_time);
  const swish = swishNumber ? (sv ? ` till ${swishNumber}` : ` to ${swishNumber}`) : "";

  switch (m.kind) {
    case "signup1":
    case "signup2":
      return sv
        ? { title: m.kind === "signup2" ? "Sista chansen: spelar du?" : "Spelar du?",
            body: `${round}. Svara ja eller nej i appen senast ${deadline}.`, url: `${roundUrl}#signup` }
        : { title: m.kind === "signup2" ? "Last chance: are you playing?" : "Are you playing?",
            body: `${round}. Answer yes or no in the app by ${deadline}.`, url: `${roundUrl}#signup` };
    case "swish":
      return sv
        ? { title: "Glöm inte att Swisha", body: `${m.amount} kr för dagens runda${swish}. Markera sedan \"Jag har betalat\" i appen.`, url: roundUrl }
        : { title: "Don't forget to Swish", body: `${m.amount} kr for today's round${swish}. Then tap \"I have paid\" in the app.`, url: roundUrl };
    case "annual":
      return sv
        ? { title: "Årsavgiften", body: `Hej ${firstName(m.full_name)}! Årsavgiften är ${m.amount} kr${swish}. Markera \"Jag har betalat\" i appen när du har Swishat.`, url: "/my-season" }
        : { title: "Annual fee", body: `Hi ${firstName(m.full_name)}! The annual fee is ${m.amount} kr${swish}. Tap \"I have paid\" in the app once you have Swished.`, url: "/my-season" };
    case "startlist":
      return sv
        ? { title: "Startlistan är klar", body: `${round}: du går i boll ${m.ball}, kl ${tee}.`, url: roundUrl }
        : { title: "The start list is out", body: `${round}: you are in group ${m.ball}, ${tee}.`, url: roundUrl };
    case "startlist_change":
      return sv
        ? { title: "Startlistan är ändrad", body: `${round}: du går nu i boll ${m.ball}, kl ${tee}. Se vilka du spelar med.`, url: roundUrl }
        : { title: "The start list has changed", body: `${round}: you are now in group ${m.ball}, ${tee}. See who you play with.`, url: roundUrl };
    case "score_check":
      return sv
        ? { title: "Stämmer din poäng?", body: `${m.extra} har registrerat ${m.amount} poäng åt dig (${round}). Fel? Rätta i appen innan Peter bekräftar.`, url: `${roundUrl}#score` }
        : { title: "Is your score right?", body: `${m.extra} logged ${m.amount} points for you (${round}). Wrong? Correct it in the app before Peter confirms.`, url: `${roundUrl}#score` };
    case "results":
      return sv
        ? { title: "Resultatet är klart 🏆", body: m.extra ? `${round}: ${m.extra} vann med ${m.amount} poäng. Se hela listan och Green Jacket-racet.` : `${round}: se hela resultatlistan i appen.`, url: roundUrl }
        : { title: "The results are in 🏆", body: m.extra ? `${round}: ${m.extra} won with ${m.amount} points. See the full list and the Green Jacket race.` : `${round}: see the full results in the app.`, url: roundUrl };
    case "late_cancel":
      return sv
        ? { title: "Sent återbud", body: `${m.extra} har lämnat återbud till ${round}. Kolla startlistan och balansera om bollarna.`, url: `${roundUrl}` }
        : { title: "Late cancellation", body: `${m.extra} has cancelled for ${round}. Check the start list and rebalance the balls.`, url: `${roundUrl}` };
    case "need_player":
      return sv
        ? { title: "Vi behöver en spelare till ⛳", body: `${round} är lagspel och vi är ett udda antal. Kan du spela? Anmäl dig i appen.`, url: `${roundUrl}#signup` }
        : { title: "We need one more player ⛳", body: `${round} is a pairs format and we are an odd number. Can you play? Sign up in the app.`, url: `${roundUrl}#signup` };
    case "sat_out":
      return sv
        ? { title: "Du står över den här gången", body: `${round}: vi blev ett udda antal i lagspel, så du står tyvärr över. Du behöver inte betala. Tack!`, url: roundUrl }
        : { title: "You sit out this time", body: `${round}: we ended up with an odd number in a pairs format, so sorry, you sit out. You don't need to pay. Thanks!`, url: roundUrl };
    case "test":
      return sv
        ? { title: "Test från Shaggers", body: "Det fungerar! Så här ser en påminnelse ut.", url: "/" }
        : { title: "Test from Shaggers", body: "It works! This is how a reminder looks.", url: "/" };
  }
}

const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);

/** A simple e-mail with one big button that opens the app. */
export function emailHtml(t: Text, appUrl: string, language: Locale) {
  const link = appUrl + t.url;
  const button = language === "sv" ? "Öppna appen" : "Open the app";
  const footer = language === "sv"
    ? "Du får detta mejl eftersom notiser inte är påslagna i appen. Slå på dem under Profil, så slipper du mejlen."
    : "You get this e-mail because notifications are not on in the app. Turn them on under Profile and the e-mails stop.";
  return `<!doctype html><html><body style="margin:0;background:#f3f4f1;font-family:Arial,Helvetica,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="100%" style="max-width:480px;background:#fff;border-radius:16px" cellpadding="0" cellspacing="0">
<tr><td style="padding:24px">
<p style="margin:0 0 4px;color:#166534;font-weight:bold;font-size:14px">SHAGGERS</p>
<h1 style="margin:0 0 12px;font-size:22px;color:#111">${esc(t.title)}</h1>
<p style="margin:0 0 20px;font-size:17px;line-height:1.5;color:#222">${esc(t.body)}</p>
<a href="${esc(link)}" style="display:inline-block;background:#166534;color:#fff;text-decoration:none;font-weight:bold;font-size:17px;padding:14px 24px;border-radius:12px">${button}</a>
<p style="margin:24px 0 0;font-size:13px;color:#555">${footer}</p>
</td></tr></table></td></tr></table></body></html>`;
}
