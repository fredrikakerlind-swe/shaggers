"use client";

import { useSyncExternalStore } from "react";

export type Platform = {
  os: "ios" | "android" | "other";
  /** Opened from the home screen (installed web app) */
  standalone: boolean;
  /** On iPhone: is this the Safari app (the only one that can add to the home screen reliably)? */
  iosBrowser: "safari" | "other";
};

let cached: Platform | null = null;

function detect(): Platform {
  if (cached) return cached;
  const ua = navigator.userAgent;
  const ios = /iPhone|iPad|iPod/.test(ua) || (ua.includes("Macintosh") && navigator.maxTouchPoints > 1);
  const android = /Android/.test(ua);
  const standalone =
    window.matchMedia("(display-mode: standalone)").matches ||
    (navigator as Navigator & { standalone?: boolean }).standalone === true;
  // Chrome, Firefox, Edge, the Google app and in-app browsers (Facebook, Instagram ...) on iPhone
  const otherIosBrowser = /CriOS|FxiOS|EdgiOS|OPiOS|GSA\/|FBAN|FBAV|Instagram|Line\//.test(ua) || !/Safari\//.test(ua);
  cached = {
    os: ios ? "ios" : android ? "android" : "other",
    standalone,
    iosBrowser: ios && otherIosBrowser ? "other" : "safari",
  };
  return cached;
}

const noop = () => () => {};

/** The visitor's phone and browser. null while rendering on the server. */
export function usePlatform(): Platform | null {
  return useSyncExternalStore(noop, detect, () => null);
}

// ---- Android: Chrome's own "Install app" prompt -----------------------------
type InstallPromptEvent = Event & { prompt: () => Promise<void> };
let installPrompt: InstallPromptEvent | null = null;
const listeners = new Set<() => void>();

if (typeof window !== "undefined") {
  window.addEventListener("beforeinstallprompt", (e) => {
    e.preventDefault();
    installPrompt = e as InstallPromptEvent;
    listeners.forEach((l) => l());
  });
  window.addEventListener("appinstalled", () => {
    installPrompt = null;
    listeners.forEach((l) => l());
  });
}

function subscribeInstall(l: () => void) {
  listeners.add(l);
  return () => listeners.delete(l);
}

/** Chrome on Android offers a one-tap install. Returns a function to show it, or null. */
export function useInstallPrompt(): (() => Promise<void>) | null {
  const ev = useSyncExternalStore(subscribeInstall, () => installPrompt, () => null);
  return ev ? () => ev.prompt() : null;
}
