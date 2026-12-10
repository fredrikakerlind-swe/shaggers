import { redirect } from "next/navigation";
import { fmt } from "@/lib/i18n";
import { getSession } from "@/lib/session";
import { logout } from "@/app/(app)/actions";

export default async function NotMemberPage() {
  const { member, email, t } = await getSession();
  if (member) redirect("/");
  return (
    <main className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-4 p-6 text-center">
      <div className="text-5xl" aria-hidden>🏌️</div>
      <h1 className="text-2xl font-bold">{t.notMember.title}</h1>
      <p className="text-gray-700">{fmt(t.notMember.body, { email })}</p>
      <form action={logout}>
        <button className="rounded-xl border border-green-800 px-4 py-2 font-semibold text-green-900">{t.common.logout}</button>
      </form>
    </main>
  );
}
