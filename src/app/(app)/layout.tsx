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
      <header className="sticky top-0 z-10 bg-green-800 pt-[env(safe-area-inset-top)] text-white">
        <div className="mx-auto max-w-xl px-4 py-3 text-lg font-bold">⛳ {t.appName}</div>
      </header>
      <main className="mx-auto max-w-xl space-y-4 p-4 pb-28">{children}</main>
      <BottomNav items={items} />
    </>
  );
}
