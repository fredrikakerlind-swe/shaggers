import Image from "next/image";
import { getDict, getLocale } from "@/lib/i18n";
import { LoginGate } from "./LoginGate";

export default async function LoginPage() {
  const t = getDict(await getLocale());
  return (
    <main className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-6 p-6 pt-[max(1.5rem,env(safe-area-inset-top))]">
      <h1 className="flex justify-center">
        <Image src="/logo.png" alt={t.appName} width={160} height={204} priority />
      </h1>
      <LoginGate t={t} />
    </main>
  );
}
