import { markPaid } from "@/app/(app)/actions";
import { fmt } from "@/lib/i18n";
import type { Dict } from "@/lib/i18n/en";
import { swishUrl } from "@/lib/swish";
import type { Payment } from "@/lib/types";
import { SubmitButton } from "./SubmitButton";

type Props = {
  t: Dict;
  kind: "round" | "annual";
  seasonId: string;
  roundId?: string;
  amount: number;
  message: string;
  payment: Payment | null;
  swishNumber: string | null;
  payeeName: string | null;
  hint?: string;
};

export function PaymentBox({ t, kind, seasonId, roundId, amount, message, payment, swishNumber, payeeName, hint }: Props) {
  if (payment?.verified_at) {
    return <p className="font-medium text-green-800">{t.pay.verified}</p>;
  }

  const marked = Boolean(payment?.marked_paid_at);
  return (
    <div className="space-y-3">
      {!marked &&
        (swishNumber ? (
          <>
            <a
              href={swishUrl(swishNumber, amount, message)}
              className="block rounded-xl bg-[#1b1b1b] px-4 py-3 text-center font-semibold text-white"
            >
              {fmt(t.pay.swish, { amount })}
            </a>
            <p className="text-center text-xs text-gray-500">
              {fmt(t.pay.swishTo, { name: payeeName ?? "", number: swishNumber })} · “{message}”
            </p>
          </>
        ) : (
          <p className="text-sm text-amber-700">{t.pay.notSet}</p>
        ))}
      {hint && !marked && <p className="text-xs text-gray-600">{hint}</p>}
      <form action={markPaid} className="flex items-center justify-between gap-2">
        <input type="hidden" name="kind" value={kind} />
        <input type="hidden" name="season_id" value={seasonId} />
        {roundId && <input type="hidden" name="round_id" value={roundId} />}
        {marked ? (
          <>
            <p className="text-sm text-gray-700">{t.pay.markedPaid}</p>
            <SubmitButton name="paid" value="no" variant="ghost" className="!px-1 text-sm">{t.pay.undo}</SubmitButton>
          </>
        ) : (
          <SubmitButton name="paid" value="yes" variant="secondary" className="w-full">✓ {t.pay.iPaid}</SubmitButton>
        )}
      </form>
    </div>
  );
}
