"use client";

import Link from "next/link";
import type { Dict } from "@/lib/i18n/en";
import { usePlatform } from "@/lib/platform";

/** Reminder on the start page for phones where the app is not on the home screen yet. */
export function InstallBanner({ t }: { t: Dict["install"] }) {
  const platform = usePlatform();
  if (!platform || platform.standalone || platform.os === "other") return null;
  return (
    <Link href="/install" className="flex items-center gap-3 rounded-2xl bg-green-800 p-4 text-white">
      <span className="text-3xl" aria-hidden>📲</span>
      <span className="flex-1">
        <span className="block font-semibold">{t.banner}</span>
        <span className="block text-sm text-green-100">{t.bannerBody}</span>
      </span>
      <span className="rounded-lg bg-white px-3 py-2 text-sm font-semibold text-green-900">{t.showMe}</span>
    </Link>
  );
}
