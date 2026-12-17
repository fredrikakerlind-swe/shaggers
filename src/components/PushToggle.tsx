"use client";

import Link from "next/link";
import { useEffect, useState, useTransition } from "react";
import { removePushSubscription, savePushSubscription } from "@/app/(app)/actions";
import type { Dict } from "@/lib/i18n/en";
import { usePlatform } from "@/lib/platform";

type State = "loading" | "needsInstall" | "unsupported" | "denied" | "off" | "on" | "notReady";

function base64ToBytes(base64: string) {
  const s = atob((base64 + "=".repeat((4 - (base64.length % 4)) % 4)).replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from(s, (c) => c.charCodeAt(0));
}

const supported = () =>
  typeof window !== "undefined" && "serviceWorker" in navigator && "PushManager" in window && "Notification" in window;

/**
 * Turn notifications on or off for this phone. On iPhone this only works
 * when the app was opened from the home screen, so it shows the way there.
 * compact: a small card for the home page that hides itself once all is well.
 */
export function PushToggle({ t, vapidKey, compact = false }: { t: Dict["push"]; vapidKey: string | null; compact?: boolean }) {
  const platform = usePlatform();
  const [state, setState] = useState<State>("loading");
  const [error, setError] = useState(false);
  const [pending, start] = useTransition();

  useEffect(() => {
    if (!platform) return;
    let alive = true;
    (async () => {
      let next: State;
      if (platform.os === "ios" && !platform.standalone) next = "needsInstall";
      else if (!supported()) next = "unsupported";
      else if (Notification.permission === "denied") next = "denied";
      else {
        const reg = await navigator.serviceWorker.ready;
        const sub = await reg.pushManager.getSubscription();
        if (sub) {
          // Tell the server again, in case it forgot this device
          void savePushSubscription(sub.toJSON() as never, navigator.userAgent);
          next = "on";
        } else next = vapidKey ? "off" : "notReady";
      }
      if (alive) setState(next);
    })().catch(() => alive && setState("unsupported"));
    return () => { alive = false; };
  }, [platform, vapidKey]);

  const turnOn = () => start(async () => {
    setError(false);
    try {
      const permission = await Notification.requestPermission();
      if (permission !== "granted") {
        setState(permission === "denied" ? "denied" : "off");
        return;
      }
      const reg = await navigator.serviceWorker.ready;
      const sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: base64ToBytes(vapidKey!) });
      const res = await savePushSubscription(sub.toJSON() as never, navigator.userAgent);
      if (!res.ok) throw new Error("save failed");
      setState("on");
    } catch {
      setError(true);
    }
  });

  const turnOff = () => start(async () => {
    const reg = await navigator.serviceWorker.ready;
    const sub = await reg.pushManager.getSubscription();
    if (sub) {
      await removePushSubscription(sub.endpoint);
      await sub.unsubscribe().catch(() => {});
    }
    setState("off");
  });

  if (state === "loading") return null;
  if (compact && (state === "on" || state === "unsupported" || state === "notReady" || state === "needsInstall")) return null;

  const box = "rounded-2xl p-4 ring-1";
  const button = "mt-3 inline-flex w-full items-center justify-center rounded-xl px-4 py-3 font-semibold disabled:opacity-60";

  if (state === "on") {
    return (
      <section className={`${box} bg-white ring-black/5`}>
        <p className="font-semibold">🔔 {t.onTitle}</p>
        <p className="text-sm text-gray-600">{t.onBody}</p>
        <button onClick={turnOff} disabled={pending} className={`${button} border border-gray-300 text-gray-700`}>{t.turnOff}</button>
      </section>
    );
  }
  if (state === "needsInstall") {
    return (
      <section className={`${box} bg-white ring-black/5`}>
        <p className="font-semibold">🔕 {t.title}</p>
        <p className="text-sm text-gray-600">{t.needsInstall}</p>
        <Link href="/install" className={`${button} bg-green-800 text-white`}>{t.showHow}</Link>
      </section>
    );
  }
  if (state === "unsupported" || state === "notReady") {
    return (
      <section className={`${box} bg-white ring-black/5`}>
        <p className="font-semibold">🔕 {t.title}</p>
        <p className="text-sm text-gray-600">{state === "unsupported" ? t.unsupported : t.notReady}</p>
      </section>
    );
  }
  if (state === "denied") {
    return (
      <section className={`${box} bg-amber-50 ring-amber-300`}>
        <p className="font-semibold">🔕 {t.deniedTitle}</p>
        <p className="text-sm">{platform?.os === "ios" ? t.deniedIos : t.deniedOther}</p>
      </section>
    );
  }
  return (
    <section className={`${box} ${compact ? "bg-green-50 ring-green-200" : "bg-white ring-black/5"}`}>
      <p className="font-semibold">🔔 {t.offTitle}</p>
      <p className="text-sm text-gray-700">{t.offBody}</p>
      <button onClick={turnOn} disabled={pending} className={`${button} bg-green-800 text-white`}>
        {pending ? "…" : t.turnOn}
      </button>
      {error && <p className="mt-2 text-sm text-red-700">{t.error}</p>}
    </section>
  );
}
