import { getDict, getLocale } from "@/lib/i18n";
import { LoginForm } from "./LoginForm";

export default async function LoginPage() {
  const t = getDict(await getLocale());
  return (
    <main className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-6 p-6">
      <div className="text-center">
        <div className="text-5xl" aria-hidden>⛳</div>
        <h1 className="mt-2 text-3xl font-bold text-green-900">{t.appName}</h1>
      </div>
      <LoginForm t={t.login} />
    </main>
  );
}
