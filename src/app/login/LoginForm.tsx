"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import type { Dict } from "@/lib/i18n/en";

export function LoginForm({ t }: { t: Dict["login"] }) {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [step, setStep] = useState<"email" | "code">("email");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function sendLink(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error } = await createClient().auth.signInWithOtp({
      email: email.trim(),
      options: { emailRedirectTo: `${window.location.origin}/auth/callback` },
    });
    setBusy(false);
    if (error) setError(t.error);
    else setStep("code");
  }

  async function verifyCode(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error } = await createClient().auth.verifyOtp({ email: email.trim(), token: code.trim(), type: "email" });
    setBusy(false);
    if (error) setError(t.codeError);
    else {
      router.replace("/");
      router.refresh();
    }
  }

  const input = "w-full rounded-xl border border-gray-300 px-4 py-3 text-lg";
  const button = "w-full rounded-xl bg-green-800 px-4 py-3 font-semibold text-white disabled:opacity-50";

  return (
    <div className="rounded-2xl bg-white p-5 shadow-sm ring-1 ring-black/5">
      <h2 className="mb-2 text-xl font-semibold">{t.title}</h2>
      {step === "email" ? (
        <form onSubmit={sendLink} className="space-y-3">
          <p className="text-sm text-gray-600">{t.intro}</p>
          <label className="block text-sm font-medium">
            {t.email}
            <input type="email" required autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} className={`mt-1 ${input}`} />
          </label>
          <button disabled={busy} className={button}>{t.send}</button>
        </form>
      ) : (
        <form onSubmit={verifyCode} className="space-y-3">
          <p className="text-sm text-gray-600">{t.sent}</p>
          <label className="block text-sm font-medium">
            {t.code}
            <input inputMode="numeric" autoComplete="one-time-code" required pattern="[0-9]{6,10}" value={code} onChange={(e) => setCode(e.target.value)} className={`mt-1 tracking-widest ${input}`} />
          </label>
          <button disabled={busy} className={button}>{t.verify}</button>
          <button type="button" onClick={() => { setStep("email"); setCode(""); }} className="w-full text-sm text-green-900 underline">
            {t.otherEmail}
          </button>
        </form>
      )}
      {error && <p className="mt-3 text-sm text-red-700">{error}</p>}
    </div>
  );
}
