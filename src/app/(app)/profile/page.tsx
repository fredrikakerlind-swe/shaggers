import { Card } from "@/components/Card";
import { PushToggle } from "@/components/PushToggle";
import { SubmitButton } from "@/components/SubmitButton";
import { getMemberSession } from "@/lib/session";
import { logout, saveProfile } from "../actions";

export default async function ProfilePage() {
  const { supabase, member, email, t } = await getMemberSession();
  const { data: vapidKey } = await supabase.rpc("vapid_public_key");
  const input = "mt-1 w-full rounded-xl border border-gray-300 px-3 py-2 text-base";
  return (
    <>
      <h1 className="text-2xl font-bold">{t.profile.title}</h1>
      <Card>
        <form action={saveProfile} className="space-y-3">
          <label className="block text-sm font-medium">
            {t.profile.name}
            <input name="full_name" defaultValue={member.full_name} className={input} />
          </label>
          <label className="block text-sm font-medium">
            {t.profile.hcp}
            <input name="hcp" inputMode="decimal" defaultValue={member.hcp ?? ""} className={input} />
          </label>
          <fieldset>
            <legend className="text-sm font-medium">{t.profile.language}</legend>
            <div className="mt-1 grid grid-cols-2 gap-2">
              {(["en", "sv"] as const).map((l) => (
                <label key={l} className="flex cursor-pointer items-center justify-center rounded-xl border border-gray-300 py-2 has-[:checked]:border-green-800 has-[:checked]:bg-green-50 has-[:checked]:font-semibold">
                  <input type="radio" name="language" value={l} defaultChecked={member.language === l} className="sr-only" />
                  {l === "en" ? `🇬🇧 ${t.profile.english}` : `🇸🇪 ${t.profile.swedish}`}
                </label>
              ))}
            </div>
          </fieldset>
          <p className="text-sm text-gray-600">{t.profile.email}: {email}</p>
          <SubmitButton className="w-full">{t.common.save}</SubmitButton>
        </form>
      </Card>
      <PushToggle t={t.push} vapidKey={(vapidKey as string | null) ?? null} />
      <p className="rounded-xl bg-white/60 p-3 text-sm text-gray-700">📱 {t.profile.install}</p>
      <form action={logout}>
        <SubmitButton variant="secondary" className="w-full">{t.common.logout}</SubmitButton>
      </form>
    </>
  );
}
