"use client";

import { useState, useTransition } from "react";
import { fmt } from "@/lib/i18n/fmt";
import type { Dict } from "@/lib/i18n/en";
import { sendCode, verifyCode, type CodeResult } from "./actions";

export function LoginForm({ t }: { t: Dict["login"] }) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [step, setStep] = useState<"email" | "code">("email");
  const [codeSent, setCodeSent] = useState(false);
  const [busy, startTransition] = useTransition();
  const [error, setError] = useState<string | null>(null);

  function showError(r: CodeResult, fallback: string) {
    setError(!r.ok && r.reason === "too_soon" ? t.tooSoon : fallback);
  }

  function onSend(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    startTransition(async () => {
      const r = await sendCode(email);
      if (r.ok) {
        setCodeSent(true);
        setStep("code");
      } else showError(r, t.error);
    });
  }

  function onVerify(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    startTransition(async () => {
      // On success the server sends us to the start page
      const r = await verifyCode(email, code);
      if (r && !r.ok) showError(r, t.codeError);
    });
  }

  const input = "w-full rounded-xl border border-gray-300 px-4 py-3 text-lg";
  const button = "w-full rounded-xl bg-green-800 px-4 py-3 text-lg font-semibold text-white disabled:opacity-50";
  const link = "w-full py-2 text-base text-green-900 underline";
  const emailField = (
    <label className="block text-sm font-medium">
      {t.email}
      <input type="email" required autoComplete="email" inputMode="email" value={email}
        onChange={(e) => setEmail(e.target.value)} className={`mt-1 ${input}`} />
    </label>
  );

  return (
    <div className="rounded-2xl bg-white p-5 shadow-sm ring-1 ring-black/5">
      <h2 className="mb-2 text-xl font-semibold">{t.title}</h2>
      {step === "email" ? (
        <form onSubmit={onSend} className="space-y-3">
          <p className="text-gray-700">{t.intro}</p>
          {emailField}
          <button disabled={busy} className={button}>{busy ? "…" : t.send}</button>
          <button type="button" onClick={() => { setStep("code"); setError(null); }} className={link}>
            {t.haveCode}
          </button>
        </form>
      ) : (
        <form onSubmit={onVerify} className="space-y-3">
          {codeSent ? <p className="text-gray-700">{fmt(t.sent, { email: email.trim() })}</p> : emailField}
          <label className="block text-sm font-medium">
            {t.code}
            <input
              inputMode="numeric"
              autoComplete="one-time-code"
              required
              pattern="[0-9 ]{6,10}"
              maxLength={10}
              placeholder="123456"
              value={code}
              onChange={(e) => setCode(e.target.value)}
              className={`mt-1 text-center text-2xl tracking-[0.4em] ${input}`}
            />
          </label>
          <button disabled={busy} className={button}>{busy ? "…" : t.verify}</button>
          <button type="button" onClick={() => { setStep("email"); setCode(""); setCodeSent(false); setError(null); }} className={link}>
            {t.otherEmail}
          </button>
        </form>
      )}
      {error && <p className="mt-3 text-red-700">{error}</p>}
    </div>
  );
}
