import Link from "next/link";
import { notFound } from "next/navigation";
import { Card } from "@/components/Card";
import { PaymentBox } from "@/components/PaymentBox";
import { RoundHeader } from "@/components/RoundHeader";
import { ScoreBox } from "@/components/ScoreBox";
import { FlightScores, type FlightPlayer } from "@/components/FlightScores";
import { dayResults, type ResultScore } from "@/lib/results";
import { SignupBox } from "@/components/SignupBox";
import { GreenJacket, jacketsByMember } from "@/components/GreenJacket";
import { MyTeeTime, Startlist } from "@/components/Startlist";
import { labelGuests, STARTLIST_SELECT, teeGroups, type StartlistRow } from "@/lib/startlist";
import { fmt } from "@/lib/i18n";
import { formatRules, roundFee, swishMessageForRound, todayInSweden } from "@/lib/format";
import { getMemberSession, getGreenJackets, getSettings, ROUND_SELECT } from "@/lib/session";
import type { Payment, Round, Season, Signup } from "@/lib/types";

export default async function RoundPage({ params, searchParams }: PageProps<"/rounds/[id]">) {
  const { id } = await params;
  const { late, saved } = await searchParams;
  const { supabase, member, t, locale } = await getMemberSession();

  const { data: round } = await supabase.from("rounds").select(ROUND_SELECT).eq("id", id).maybeSingle<Round>();
  if (!round) notFound();
  const [{ data: season }, { data: signupRows }, { data: payment }, { data: scores }, settings, { data: startRows }] = await Promise.all([
    supabase.from("seasons").select("*").eq("id", round.season_id).single<Season>(),
    supabase.from("signups").select("member_id, attending, tee_preference, can_sit_out, sat_out, cancelled_late, members(full_name, is_guest)").eq("round_id", id),
    supabase.from("payments").select("*").eq("round_id", id).eq("member_id", member.id).maybeSingle<Payment>(),
    supabase.from("scores").select("part, points, penalty, hcp, status").eq("round_id", id).eq("member_id", member.id),
    getSettings(),
    // Only returns rows once the admin has published the list (database rule)
    supabase.from("startlist").select(STARTLIST_SELECT).eq("round_id", id),
  ]);
  if (!season) notFound();

  const all = labelGuests((signupRows ?? []) as unknown as (Signup & { members: { full_name: string; is_guest?: boolean } | null })[], t.common.guest);
  const mine = all.find((s) => s.member_id === member.id) ?? null;
  const attending = all.filter((s) => s.attending)
    .map((s) => ({ id: s.member_id, name: s.members?.full_name ?? "?" }))
    .sort((a, b) => a.name.localeCompare(b.name));
  const jackets = jacketsByMember(await getGreenJackets());
  const rules = formatRules(round.game_formats, locale);
  const notes = locale === "sv" ? round.notes_sv : round.notes_en;
  const played = round.play_date <= todayInSweden();
  const competition = round.kind === "competition" && !round.cancelled;
  const published = Boolean(round.startlist_published_at);
  const groups = published ? teeGroups(labelGuests((startRows ?? []) as unknown as StartlistRow[], t.common.guest), round, season) : [];
  const [{ data: flightRows }, { data: resultRows }] = await Promise.all([
    published && played
      ? supabase.rpc("flight_scores", { p_round: id })
      : Promise.resolve({ data: [] }),
    round.results_published_at
      ? supabase.from("scores").select("member_id, part, points, penalty, net_points, hcp, members!scores_member_id_fkey(full_name, is_guest)")
          .eq("round_id", id).eq("status", "confirmed")
      : Promise.resolve({ data: [] }),
  ]);
  const flight = (flightRows ?? []) as FlightPlayer[];
  const sl = (startRows ?? []) as unknown as StartlistRow[];
  const results = round.results_published_at
    ? dayResults(round, labelGuests((resultRows ?? []) as unknown as ResultScore[], t.common.guest), (mid) => {
        const r = sl.find((x) => x.member_id === mid);
        return r?.team ? `${r.group_no}${r.team}` : null;
      })
    : [];
  const lateMessage = late === "ok" ? t.startlist.lateOk : late === "full" ? t.startlist.lateFull : late === "too_late" ? t.startlist.lateTooLate
    : late === "cancelled" ? t.round.cancelOk : late === "cancel_too_late" ? t.round.cancelTooLate : null;

  return (
    <>
      <Link href="/schedule" className="text-sm text-green-900 underline">← {t.nav.schedule}</Link>
      <Card className="space-y-3">
        <RoundHeader round={round} season={season} t={t} locale={locale} />
        {rules && (
          <div>
            <h3 className="text-sm font-semibold">{t.round.rules}</h3>
            <p className="whitespace-pre-line text-sm text-gray-700">{rules}</p>
            {round.game_formats?.team_size && round.game_formats.team_size > 1 && (
              <p className="text-sm text-gray-700">{fmt(t.round.teamSize, { n: round.game_formats.team_size })}</p>
            )}
            {round.game_formats?.double_points_net_birdie && <p className="text-sm font-medium text-green-800">{t.round.doublePoints}</p>}
          </div>
        )}
        {notes && <p className="whitespace-pre-line rounded-lg bg-amber-50 p-3 text-sm">{notes}</p>}
      </Card>

      {competition && (
        <Card className="space-y-3">
          <div id="signup" className="scroll-mt-20" />
          {lateMessage && (
            <p className={`rounded-lg p-3 text-sm ${late === "ok" ? "bg-green-50 text-green-900" : "bg-amber-50"}`}>{lateMessage}</p>
          )}
          {published && mine?.attending && <MyTeeTime groups={groups} myId={member.id} t={t} />}
          <SignupBox round={round} signup={mine} t={t} locale={locale} />
        </Card>
      )}

      {competition && mine?.attending && (
        <Card>
          <h3 className="mb-2 font-semibold">{t.pay.title}</h3>
          <PaymentBox
            t={t} kind="round" seasonId={season.id} roundId={round.id}
            amount={roundFee(round, season)} message={swishMessageForRound(round)}
            payment={payment} swishNumber={settings.swish_number} payeeName={settings.swish_payee_name}
            hint={t.pay.lateWarning}
          />
        </Card>
      )}

      {competition && (
        <Card>
          <div id="score" className="scroll-mt-20" />
          {played && flight.length > 0 ? (
            <FlightScores round={round} players={flight} t={t} saved={typeof saved === "string" ? saved : undefined} />
          ) : played ? (
            <ScoreBox round={round} scores={scores ?? []} memberHcp={member.hcp} t={t} />
          ) : (
            <>
              <h3 className="font-semibold">{t.score.title}</h3>
              <p className="text-sm text-gray-600">{t.score.notYet}</p>
            </>
          )}
        </Card>
      )}

      {competition && results.length > 0 && (
        <Card>
          <h3 className="mb-2 font-semibold">🏆 {t.results.title}</h3>
          <ol className="divide-y divide-gray-200 text-sm">
            {results.map((x, i) => (
              <li key={x.ids.join()} className={`flex items-baseline gap-2 py-1.5 ${x.ids.includes(member.id) ? "bg-green-50" : ""} ${i === 0 ? "font-bold" : ""}`}>
                <span className="w-6 text-right text-gray-500">{i + 1}.</span>
                <span className="min-w-0 flex-1">
                  {x.names.join(" & ")}
                  {x.ids.length === 1 && <GreenJacket years={jackets.get(x.ids[0])} />}
                  {x.penalty > 0 && <span className="ml-1 text-xs font-normal text-red-700">({fmt(t.results.late, { n: x.penalty })})</span>}
                </span>
                <span className="tabular-nums">{x.points} p</span>
              </li>
            ))}
          </ol>
        </Card>
      )}

      {competition && published && (
        <Card>
          <h3 className="mb-2 font-semibold">{t.startlist.title}</h3>
          <Startlist groups={groups} myId={member.id} t={t} jackets={jackets} />
        </Card>
      )}

      {competition && !published && (
        <Card>
          <h3 className="mb-2 font-semibold">{fmt(t.round.attending, { n: attending.length })}</h3>
          {attending.length ? (
            <ul className="grid grid-cols-2 gap-x-3 text-sm">{attending.map((a) => <li key={a.id}>{a.name}<GreenJacket years={jackets.get(a.id)} /></li>)}</ul>
          ) : (
            <p className="text-sm text-gray-500">{t.common.none}</p>
          )}
          {!played && <p className="mt-2 text-sm text-gray-600">{t.startlist.notYet}</p>}
        </Card>
      )}
    </>
  );
}
