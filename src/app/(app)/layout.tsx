import Image from "next/image";
import Link from "next/link";
import { BottomNav } from "@/components/BottomNav";
import { getMemberSession } from "@/lib/session";

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const { t } = await getMemberSession();
  const items = [
    { href: "/", label: t.nav.home, icon: "⛳" },
    { href: "/schedule", label: t.nav.schedule, icon: "📅" },
    { href: "/my-season", label: t.nav.mySeason, icon: "📈" },
    { href: "/leaderboard", label: t.nav.leaderboard, icon: "🏆" },
    { href: "/profile", label: t.nav.profile, icon: "👤" },
  ];
  return (
    <>
      <header className="sticky top-0 z-10 border-b border-black/10 bg-white pt-[env(safe-area-inset-top)]">
        <Link href="/" className="mx-auto flex max-w-xl items-center gap-2 px-4 py-1.5">
          <Image src="/logo.png" alt="" width={36} height={46} priority />
          <span className="text-lg font-bold text-green-900">{t.appName}</span>
        </Link>
      </header>
      <main className="mx-auto max-w-xl space-y-4 p-4 pb-28">{children}</main>
      <BottomNav items={items} />
    </>
  );
}
