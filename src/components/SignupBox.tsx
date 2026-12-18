import { lateCancel, lateSignup, saveSignup, setCanSitOut } from "@/app/(app)/actions";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import type { Locale } from "@/lib/i18n";
import { formatDateTime, todayInSweden } from "@/lib/format";
import type { Round, Signup } from "@/lib/types";
import { Badge } from "./Card";
import { SubmitButton } from "./SubmitButton";

export function SignupBox({ round, signup, t, locale }: { round: Round; signup: Signup | null; t: Dict; locale: Locale }) {
  const open = !round.cancelled && round.signup_closes_at && new Date(round.signup_closes_at) > new Date();
  const when = round.signup_closes_at ? formatDateTime(round.signup_closes_at, locale) : "";

  const status = !signup ? (
    <Badge tone="amber">{t.round.notAnswered}</Badge>
  ) : signup.attending ? (
    <Badge tone="green">{t.round.youAreIn}{signup.tee_preference !== "none" ? ` · ${signup.tee_preference === "early" ? t.round.prefEarly : t.round.prefLate}` : ""}</Badge>
  ) : (
    <Badge>{t.round.youAreOut}</Badge>
  );

  const pref = signup?.tee_preference ?? "none";
  // Pairs formats need an even number: you can offer to sit out if we end up odd
  const pairs = round.game_formats?.scoring === "team" && round.game_formats.team_size === 2;
  const canVolunteer = pairs && !round.cancelled && Boolean(signup?.attending) && round.play_date >= todayInSweden();
  const volunteer = canVolunteer && (
    <form action={setCanSitOut} className="space-y-1 rounded-lg bg-gray-50 p-3 text-sm">
      <input type="hidden" name="round_id" value={round.id} />
      <input type="hidden" name="value" value={signup?.can_sit_out ? "no" : "yes"} />
      <p className="text-gray-700">{signup?.can_sit_out ? t.round.sitOutYes : t.round.sitOutAsk}</p>
      <SubmitButton variant="ghost" className="!px-0 !py-1 text-sm underline">
        {signup?.can_sit_out ? t.round.sitOutUndo : t.round.sitOutOffer}
      </SubmitButton>
    </form>
  );
  const prefChoice = (
    <fieldset>
      <legend className="mb-1 text-sm text-gray-600">{t.round.preference}</legend>
      <div className="grid grid-cols-3 gap-2 text-sm">
        {(["none", "early", "late"] as const).map((p) => (
          <label key={p} className="flex cursor-pointer items-center justify-center rounded-lg border border-gray-300 px-2 py-2 text-center has-[:checked]:border-green-800 has-[:checked]:bg-green-50 has-[:checked]:font-semibold">
            <input type="radio" name="tee_preference" value={p} defaultChecked={pref === p} className="sr-only" />
            {p === "none" ? t.round.prefNone : p === "early" ? t.round.prefEarly : t.round.prefLate}
          </label>
        ))}
      </div>
    </fieldset>
  );

  if (!open) {
    // After the deadline: you may still join if there is room (checked by the database)
    const lateOpen = !round.cancelled && !signup?.attending && !signup?.sat_out && round.play_date >= todayInSweden();
    // Signed up but can't come after all: a late cancellation (Peter is told)
    const cancelOpen = !round.cancelled && Boolean(signup?.attending) && round.play_date >= todayInSweden();
    return (
      <div className="space-y-2">
        <div className="flex items-center justify-between gap-2">
          <h3 className="font-semibold">{t.round.signupTitle}</h3>
          {status}
        </div>
        <p className="text-sm text-gray-600">{signup ? fmt(t.round.closed, { when }) : t.round.closedNoAnswer}</p>
        {signup?.sat_out && <p className="rounded-lg bg-amber-50 p-3 text-sm">{t.round.satOut}</p>}
        {volunteer}
        {lateOpen && (
          <form action={lateSignup} className="space-y-3 border-t pt-3">
            <input type="hidden" name="round_id" value={round.id} />
            <h3 className="font-semibold">{t.startlist.lateTitle}</h3>
            <p className="text-sm text-gray-600">{t.startlist.lateBody}</p>
            {prefChoice}
            <SubmitButton className="w-full">{t.startlist.lateButton}</SubmitButton>
          </form>
        )}
        {cancelOpen && (
          <details className="border-t pt-3">
            <summary className="cursor-pointer text-sm font-medium text-red-700">{t.round.cancelTitle}</summary>
            <form action={lateCancel} className="mt-2 space-y-2">
              <input type="hidden" name="round_id" value={round.id} />
              <p className="text-sm text-gray-600">{t.round.cancelBody}</p>
              <SubmitButton variant="secondary" className="w-full !border-red-700 !text-red-700">{t.round.cancelButton}</SubmitButton>
            </form>
          </details>
        )}
      </div>
    );
  }

  return (
    <div className="space-y-3">
    <form action={saveSignup} className="space-y-3">
      <input type="hidden" name="round_id" value={round.id} />
      <div className="flex items-center justify-between gap-2">
        <h3 className="font-semibold">{t.round.signupTitle}</h3>
        {status}
      </div>
      {prefChoice}
      <div className="grid grid-cols-2 gap-2">
        <SubmitButton name="attending" value="yes">{t.round.yes}</SubmitButton>
        <SubmitButton name="attending" value="no" variant="secondary">{t.round.no}</SubmitButton>
      </div>
      <p className="text-xs text-gray-500">{fmt(t.round.closes, { when })}</p>
    </form>
    {volunteer}
    </div>
  );
}
