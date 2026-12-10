import Image from "next/image";
import { getDict, getLocale } from "@/lib/i18n";
import { LoginForm } from "./LoginForm";

export default async function LoginPage() {
  const t = getDict(await getLocale());
  return (
    <main className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-6 p-6">
      <h1 className="flex justify-center">
        <Image src="/logo.png" alt={t.appName} width={200} height={255} priority />
      </h1>
      <LoginForm t={t.login} />
    </main>
  );
}
