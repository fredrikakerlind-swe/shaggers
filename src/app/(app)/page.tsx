import Link from "next/link";
import { Card } from "@/components/Card";
import { InstallBanner } from "@/components/InstallBanner";
import { PushToggle } from "@/components/PushToggle";
import { PaymentBox } from "@/components/PaymentBox";
import { RoundHeader } from "@/components/RoundHeader";
import { SignupBox } from "@/components/SignupBox";
import { MyTeeTime } from "@/components/Startlist";
import { labelGuests, STARTLIST_SELECT, teeGroups, type StartlistRow } from "@/lib/startlist";
import { fmt } from "@/lib/i18n";
import { formatDate, roundFee, swishMessageForRound, todayInSweden } from "@/lib/format";
import { getMySeasonData } from "@/lib/queries";
import { getCurrentSeason, getMemberSession, getSettings, ROUND_SELECT } from "@/lib/session";
import type { Round } from "@/lib/types";

export default async function HomePage() {
  const { supabase, member, t, locale } = await getMemberSession();
  const [season, settings] = await Promise.all([getCurrentSeason(), getSettings()]);
  const firstName = member.full_name.split(" ")[0];

  if (!season) {
    return <h1 className="text-2xl font-bold">{fmt(t.home.hello, { name: firstName })}</h1>;
  }

  const today = todayInSweden();
  const [{ data }, { signups, payments, scores }, { data: vapidKey }] = await Promise.all([
    supabase.from("rounds").select(ROUND_SELECT).eq("season_id", season.id).order("play_date"),
    getMySeasonData(season.id),
    supabase.rpc("vapid_public_key"),
  ]);
  const rounds = (data ?? []) as Round[];
  const next = rounds.find((r) => r.play_date >= today && !r.cancelled);

  // The latest played round where I was signed up but have no score yet
  const toLog = [...rounds].reverse().find(
    (r) => r.kind === "competition" && !r.cancelled && r.play_date <= today && r.id !== next?.id &&
      signups.some((s) => s.round_id === r.id && s.attending) && !scores.some((s) => s.round_id === r.id),
  );

  const annual = payments.find((p) => p.kind === "annual") ?? null;
  const signup = next ? signups.find((s) => s.round_id === next.id) ?? null : null;
  const roundPayment = next ? payments.find((p) => p.round_id === next.id) ?? null : null;
  // My tee time, once the start list is published
  const startRows = next?.startlist_published_at && signup?.attending
    ? (await supabase.from("startlist").select(STARTLIST_SELECT).eq("round_id", next.id)).data
    : null;
  const groups = next && startRows ? teeGroups(labelGuests(startRows as unknown as StartlistRow[], t.common.guest), next, season) : null;

  return (
    <>
      <h1 className="text-2xl font-bold">{fmt(t.home.hello, { name: firstName })}</h1>
      <InstallBanner t={t.install} />
      <PushToggle t={t.push} vapidKey={(vapidKey as string | null) ?? null} compact />

      {toLog && (
        <Link href={`/rounds/${toLog.id}#score`} className="block rounded-2xl bg-amber-100 p-4 ring-1 ring-amber-300">
          <p className="font-semibold">✍️ {t.home.lastRound}</p>
          <p className="text-sm">{fmt(t.home.lastRoundBody, { date: formatDate(toLog.play_date, locale) })}</p>
        </Link>
      )}

      <Card className="space-y-4">
        <p className="text-xs font-semibold uppercase tracking-wide text-gray-500">{t.home.nextRound}</p>
        {next ? (
          <>
            <Link href={`/rounds/${next.id}`} className="block">
              <RoundHeader round={next} season={season} t={t} locale={locale} />
              <span className="text-sm text-green-900 underline">{t.round.details} →</span>
            </Link>
            {groups && <MyTeeTime groups={groups} myId={member.id} t={t} />}
            {next.kind === "competition" && <SignupBox round={next} signup={signup} t={t} locale={locale} />}
            {next.kind === "competition" && signup?.attending && (
              <div className="border-t pt-4">
                <h3 className="mb-2 font-semibold">{t.pay.title}</h3>
                <PaymentBox
                  t={t} kind="round" seasonId={season.id} roundId={next.id}
                  amount={roundFee(next, season)} message={swishMessageForRound(next)}
                  payment={roundPayment} swishNumber={settings.swish_number} payeeName={settings.swish_payee_name}
                  hint={t.pay.lateWarning}
                />
              </div>
            )}
          </>
        ) : (
          <p>{t.home.noRounds}</p>
        )}
      </Card>

      {!annual?.verified_at && (
        <Card className="space-y-2">
          <h3 className="font-semibold">{fmt(t.home.annualFee, { year: season.year })} – {season.annual_fee} {t.common.kr}</h3>
          {season.annual_fee_due && <p className="text-sm text-gray-600">{fmt(t.pay.dueBy, { date: formatDate(season.annual_fee_due, locale, true) })}</p>}
          <PaymentBox
            t={t} kind="annual" seasonId={season.id} amount={season.annual_fee}
            message={`Shaggers ${season.year}`} payment={annual}
            swishNumber={settings.swish_number} payeeName={settings.swish_payee_name}
          />
        </Card>
      )}
    </>
  );
}
