"use client";

import { useEffect } from "react";
// Loaded on every page so Android's "install app" offer is caught early
import "@/lib/platform";

export function RegisterServiceWorker() {
  useEffect(() => {
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.register("/sw.js").catch(() => {});
    }
  }, []);
  return null;
}
