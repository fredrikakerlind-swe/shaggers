"use client";

import { useState } from "react";
import { InstallGuide } from "@/components/InstallGuide";
import type { Dict } from "@/lib/i18n/en";
import { usePlatform } from "@/lib/platform";
import { LoginForm } from "./LoginForm";

/**
 * On an iPhone in Safari we first show how to put the app on the home screen:
 * the app there has its own login, so logging in in Safari first would be wasted.
 * Everywhere else (home screen app, Android, computer) the login form comes first.
 */
export function LoginGate({ t }: { t: Dict }) {
  const platform = usePlatform();
  const [browserLogin, setBrowserLogin] = useState(false);

  if (platform?.os === "ios" && !platform.standalone && !browserLogin) {
    return (
      <>
        <InstallGuide t={t.install} />
        <button type="button" onClick={() => setBrowserLogin(true)} className="w-full py-3 text-base text-green-900 underline">
          {t.login.browserInstead}
        </button>
      </>
    );
  }

  return (
    <>
      <LoginForm t={t.login} />
      {platform?.os === "android" && !platform.standalone && <InstallGuide t={t.install} />}
    </>
  );
}
