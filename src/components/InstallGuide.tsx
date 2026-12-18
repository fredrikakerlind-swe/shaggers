"use client";

import { useState } from "react";
import { fmt } from "@/lib/i18n/fmt";
import type { Dict } from "@/lib/i18n/en";
import { useInstallPrompt, usePlatform } from "@/lib/platform";

type T = Dict["install"];

/**
 * Step-by-step guide, with pictures, for putting the app on the home screen.
 * Shows the steps for the visitor's own phone (iPhone or Android).
 */
export function InstallGuide({ t }: { t: T }) {
  const platform = usePlatform();
  const install = useInstallPrompt();
  if (!platform) return null;
  // Only rendered in the browser (platform is null on the server), so window is safe here
  const appUrl = window.location.origin;

  if (platform.standalone) {
    return <p className="rounded-2xl bg-green-50 p-4 text-center font-semibold text-green-900">{t.installed}</p>;
  }

  return (
    <section className="space-y-4">
      <div>
        <h2 className="text-xl font-bold">{t.title}</h2>
        <p className="mt-1">{t.why}</p>
        <p className="mt-2 rounded-xl bg-amber-50 p-3 text-sm ring-1 ring-amber-200">🔔 {t.notifications}</p>
      </div>

      {platform.os === "ios" && (
        <ol className="space-y-4">
          {platform.iosBrowser === "other" && (
            <Step n={0} text={t.openSafariTitle}>
              <p className="text-sm">{t.openSafari}</p>
              <CopyUrl url={appUrl} t={t} />
            </Step>
          )}
          <Step n={1} text={t.iosMenu} hint={t.iosMenuHint}>
            <SafariToolbar />
          </Step>
          <Step n={2} text={fmt(t.iosShare, { label: t.ui.share })}>
            <PageMenu t={t} />
          </Step>
          <Step n={3} text={fmt(t.iosMore, { label: t.ui.viewMore })}>
            <ShareSheet t={t} />
          </Step>
          <Step n={4} text={fmt(t.iosAdd, { label: t.ui.addToHome })}>
            <ShareList t={t} />
          </Step>
          <Step n={5} text={fmt(t.iosConfirm, { webApp: t.ui.openAsWebApp, add: t.ui.add })}>
            <AddScreen t={t} />
          </Step>
          <Step n={6} text={t.iosDone}>
            <HomeScreen />
          </Step>
        </ol>
      )}

      {platform.os === "android" && (
        <>
          {install && (
            <button onClick={install} className="w-full rounded-xl bg-green-800 px-4 py-4 text-lg font-semibold text-white">
              📲 {t.androidButton}
            </button>
          )}
          <ol className="space-y-4">
            <Step n={1} text={t.androidMenu}>
              <ChromeToolbar />
            </Step>
            <Step n={2} text={fmt(t.androidAdd, { label: t.ui.androidAdd, install: t.ui.androidInstall })}>
              <ChromeMenu t={t} />
            </Step>
            <Step n={3} text={t.androidDone}>
              <HomeScreen />
            </Step>
          </ol>
        </>
      )}

      {platform.os === "other" && (
        <div className="space-y-2">
          <p>{t.desktop}</p>
          <CopyUrl url={appUrl} t={t} />
        </div>
      )}
    </section>
  );
}

function Step({ n, text, hint, children }: { n: number; text: string; hint?: string; children: React.ReactNode }) {
  return (
    <li className="rounded-2xl bg-white p-4 shadow-sm ring-1 ring-black/5">
      <div className="mb-3 flex gap-3">
        <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-green-800 font-bold text-white">
          {n === 0 ? "!" : n}
        </span>
        <div>
          <p className="font-semibold">{text}</p>
          {hint && <p className="mt-1 text-sm text-gray-600">{hint}</p>}
        </div>
      </div>
      {children}
    </li>
  );
}

function CopyUrl({ url, t }: { url: string; t: T }) {
  const [copied, setCopied] = useState(false);
  return (
    <div className="flex items-center gap-2 rounded-xl bg-gray-100 p-2">
      <span className="flex-1 truncate px-2 font-mono text-base">{url.replace(/^https?:\/\//, "")}</span>
      <button
        type="button"
        onClick={() => navigator.clipboard?.writeText(url).then(() => setCopied(true), () => {})}
        className="rounded-lg bg-green-800 px-3 py-2 text-sm font-semibold text-white"
      >
        {copied ? t.copied : t.copy}
      </button>
    </div>
  );
}

// ---------------------------------------------------------------- pictures
// Simple drawings of what the phone shows. The part to tap has a red ring.

const ring = "ring-4 ring-red-500 ring-offset-2 rounded-xl";

function ShareIcon({ className = "h-7 w-7" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <path d="M12 3v12M7.5 7.5 12 3l4.5 4.5" />
      <path d="M8 10H6a1 1 0 0 0-1 1v9a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-9a1 1 0 0 0-1-1h-2" />
    </svg>
  );
}

function AddIcon() {
  return (
    <svg viewBox="0 0 24 24" className="h-6 w-6" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" aria-hidden>
      <rect x="3.5" y="3.5" width="17" height="17" rx="4" />
      <path d="M12 8v8M8 12h8" />
    </svg>
  );
}

function Phone({ children }: { children: React.ReactNode }) {
  return <div className="overflow-hidden rounded-2xl bg-gray-100 p-3 text-gray-900 ring-1 ring-black/10">{children}</div>;
}

/** Safari in iOS 26/27: address bar at the bottom, the page menu ≡ at its left end. */
function SafariToolbar() {
  return (
    <Phone>
      <div className="flex items-center gap-2">
        <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-white text-2xl leading-none text-gray-700 shadow">‹</span>
        <span className="flex min-w-0 flex-1 items-center gap-2 rounded-full bg-white py-1.5 pl-1.5 pr-3 shadow">
          <span className={`flex h-8 w-8 shrink-0 items-center justify-center ${ring} !rounded-full`} aria-label="≡">
            <MenuIcon />
          </span>
          <span className="flex-1 truncate text-center text-sm text-gray-700">shaggers.vercel.app</span>
          <span className="text-lg leading-none text-gray-500">↻</span>
        </span>
        <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-white text-gray-700 shadow">
          <TabsIcon />
        </span>
      </div>
    </Phone>
  );
}

function PrintIcon() {
  return (
    <svg viewBox="0 0 24 24" className="h-6 w-6" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinejoin="round" aria-hidden>
      <path d="M7 9V4h10v5M7 17H5a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-2" />
      <rect x="7" y="14" width="10" height="6" rx="1" />
    </svg>
  );
}

function ChevronDown() {
  return (
    <svg viewBox="0 0 24 24" className="h-7 w-7" fill="none" stroke="currentColor" strokeWidth={2.4} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <path d="m6 9 6 6 6-6" />
    </svg>
  );
}

function MenuIcon() {
  return (
    <svg viewBox="0 0 24 24" className="h-6 w-6 text-gray-800" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" aria-hidden>
      <path d="M5 7h14M5 12h14M5 17h9" />
    </svg>
  );
}

function TabsIcon() {
  return (
    <svg viewBox="0 0 24 24" className="h-6 w-6" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinejoin="round" aria-hidden>
      <rect x="8" y="8" width="12" height="12" rx="2.5" />
      <path d="M16 5.5A2.5 2.5 0 0 0 13.5 4h-7A2.5 2.5 0 0 0 4 6.5v7A2.5 2.5 0 0 0 5.5 16" />
    </svg>
  );
}

/** The menu that opens from ≡, with Share at the top. */
function PageMenu({ t }: { t: T }) {
  const row = "flex items-center gap-3 px-4 py-3";
  return (
    <Phone>
      <div className="mx-auto w-11/12 space-y-1 rounded-2xl bg-white py-2 shadow">
        <div className={`${row} font-semibold ${ring}`}><ShareIcon className="h-6 w-6" /><span>{t.ui.share}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">☆</span><span>{t.ui.bookmarkIn}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">⌕</span><span>{t.ui.findOnPage}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">⊕</span><span>{t.ui.pageZoom}</span></div>
      </div>
    </Phone>
  );
}

/** The share sheet: apps in a row, then round buttons. "View More" is the last round button. */
function ShareSheet({ t }: { t: T }) {
  const round = "flex h-12 w-12 items-center justify-center rounded-full bg-gray-200 text-lg text-gray-700";
  const label = "mt-1 text-center text-xs leading-tight";
  return (
    <Phone>
      <div className="rounded-2xl bg-white p-3 shadow">
        <div className="flex items-center gap-3 border-b border-gray-200 pb-3">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/icons/icon-192.png" alt="" className="h-12 w-12 rounded-xl ring-1 ring-black/10" />
          <div className="min-w-0">
            <p className="font-semibold">Shaggers</p>
            <p className="truncate text-sm text-gray-500">shaggers.vercel.app</p>
          </div>
        </div>
        <div className="flex justify-between gap-2 border-b border-gray-200 py-3">
          {["bg-sky-500", "bg-green-500", "bg-blue-500", "bg-amber-200"].map((c) => (
            <span key={c} className={`h-11 w-11 rounded-xl ${c}`} />
          ))}
        </div>
        <div className="grid grid-cols-4 gap-2 pt-3">
          <div className="flex flex-col items-center"><span className={round}>⧉</span><span className={label}>{t.ui.copy}</span></div>
          <div className="flex flex-col items-center"><span className={round}><PrintIcon /></span><span className={label}>{t.ui.print}</span></div>
          <div className="flex flex-col items-center"><span className={round}>☆</span><span className={label}>{t.ui.bookmark}</span></div>
          <div className="flex flex-col items-center">
            <span className={`${round} ${ring} !rounded-full`}><ChevronDown /></span>
            <span className={`${label} font-semibold`}>{t.ui.viewMore}</span>
          </div>
        </div>
      </div>
    </Phone>
  );
}

/** After "View More": a list, with Add to Home Screen at the bottom. */
function ShareList({ t }: { t: T }) {
  const row = "flex items-center gap-3 px-4 py-3";
  return (
    <Phone>
      <div className="divide-y divide-gray-200 rounded-2xl bg-white shadow">
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">👓</span><span>{t.ui.readingList}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">📖</span><span>{t.ui.bookmarkIn}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">☆</span><span>{t.ui.favorites}</span></div>
        <div className={`${row} text-gray-500`}><span className="w-6 text-center">⌕</span><span>{t.ui.findOnPage}</span></div>
        <div className={`${row} bg-white font-semibold ${ring}`}><AddIcon /><span>{t.ui.addToHome}</span></div>
      </div>
    </Phone>
  );
}

function AddScreen({ t }: { t: T }) {
  return (
    <Phone>
      <div className="rounded-xl bg-white">
        <div className="flex items-center justify-between gap-2 px-3 py-3 text-sm">
          <span className="text-blue-600">{t.ui.cancel}</span>
          <span className={`whitespace-nowrap px-2 py-0.5 font-semibold text-blue-600 ${ring}`}>{t.ui.add}</span>
        </div>
        <div className="flex items-center gap-3 border-t px-3 py-3">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/icons/icon-192.png" alt="" className="h-12 w-12 rounded-xl ring-1 ring-black/10" />
          <span className="text-lg">Shaggers</span>
        </div>
        <div className="flex items-center justify-between border-t px-3 py-3">
          <span>{t.ui.openAsWebApp}</span>
          <span className="flex h-7 w-12 items-center justify-end rounded-full bg-green-500 p-0.5">
            <span className="h-6 w-6 rounded-full bg-white shadow" />
          </span>
        </div>
      </div>
    </Phone>
  );
}

function HomeScreen() {
  return (
    <Phone>
      <div className="grid grid-cols-4 gap-3 rounded-xl bg-gradient-to-b from-sky-300 to-indigo-400 p-4">
        {Array.from({ length: 7 }).map((_, i) => (
          <span key={i} className="aspect-square rounded-xl bg-white/40" />
        ))}
        <span className="flex flex-col items-center gap-1">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/icons/icon-192.png" alt="" className={`aspect-square w-full rounded-xl ${ring}`} />
          <span className="text-xs font-semibold text-white drop-shadow">Shaggers</span>
        </span>
      </div>
    </Phone>
  );
}

function ChromeToolbar() {
  return (
    <Phone>
      <div className="flex items-center gap-3 rounded-full bg-white px-4 py-2 shadow">
        <span className="flex-1 truncate rounded-full bg-gray-100 px-3 py-1 text-sm text-gray-700">shaggers.vercel.app</span>
        <span className={`px-2 text-2xl font-bold leading-none ${ring}`}>⋮</span>
      </div>
    </Phone>
  );
}

function ChromeMenu({ t }: { t: T }) {
  const row = "flex items-center gap-3 px-4 py-3";
  return (
    <Phone>
      <div className="divide-y divide-gray-200 rounded-xl bg-white">
        <div className={row}><span className="text-gray-500">☆</span><span>{t.ui.bookmark}</span></div>
        <div className={`${row} font-semibold ${ring}`}><AddIcon /><span>{t.ui.androidAdd}</span></div>
      </div>
    </Phone>
  );
}
