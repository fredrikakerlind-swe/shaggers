import { cookies, headers } from "next/headers";
import { en, type Dict } from "./en";
import { sv } from "./sv";

export type Locale = "en" | "sv";
export const LOCALE_COOKIE = "lang";
const dictionaries: Record<Locale, Dict> = { en, sv };

/** Language for the current request: cookie first, then the browser's language. */
export async function getLocale(): Promise<Locale> {
  const c = (await cookies()).get(LOCALE_COOKIE)?.value;
  if (c === "en" || c === "sv") return c;
  const accept = (await headers()).get("accept-language") ?? "";
  return accept.toLowerCase().startsWith("sv") ? "sv" : "en";
}

export function getDict(locale: Locale): Dict {
  return dictionaries[locale];
}

/** Replace {placeholders} in a text. */
export function fmt(text: string, vars: Record<string, string | number> = {}): string {
  return text.replace(/\{(\w+)\}/g, (_, k) => String(vars[k] ?? `{${k}}`));
}
