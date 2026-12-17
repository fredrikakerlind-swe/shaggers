import Image from "next/image";
import Link from "next/link";
import { InstallGuide } from "@/components/InstallGuide";
import { getDict, getLocale } from "@/lib/i18n";

/** The home screen guide. Open to everyone, also before logging in. */
export default async function InstallPage() {
  const t = getDict(await getLocale());
  return (
    <main className="mx-auto max-w-md space-y-4 p-4 pt-[max(1rem,env(safe-area-inset-top))] pb-10">
      <div className="flex items-center gap-3">
        <Link href="/" className="rounded-lg px-2 py-1 text-green-900 underline">‹ {t.install.back}</Link>
        <Image src="/logo.png" alt="" width={36} height={46} className="ml-auto" />
      </div>
      <InstallGuide t={t.install} />
    </main>
  );
}
