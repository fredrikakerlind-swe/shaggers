import { createServerClient } from "@supabase/ssr";
import { SUPABASE_KEY, SUPABASE_URL } from "./env";
import { NextResponse, type NextRequest } from "next/server";

const PUBLIC_PATHS = ["/login", "/auth", "/install", "/api/keepalive", "/api/jobs"];

/** The login cookies Supabase uses (one or more parts: sb-<project>-auth-token, .0, .1 ...). */
const AUTH_COOKIE = /^sb-.+-auth-token(\.\d+)?$/;
/** Same lifetime as @supabase/ssr uses: 400 days, the most browsers allow. */
const COOKIE_MAX_AGE = 400 * 24 * 60 * 60;

/** Refreshes the login session on every request and sends logged-out users to /login. */
export async function updateSession(request: NextRequest) {
  let response = NextResponse.next({ request });

  const supabase = createServerClient(
    SUPABASE_URL,
    SUPABASE_KEY,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet, headers) {
          cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
          response = NextResponse.next({ request });
          cookiesToSet.forEach(({ name, value, options }) =>
            response.cookies.set(name, value, options),
          );
          Object.entries(headers).forEach(([key, value]) => response.headers.set(key, value));
        },
      },
    },
  );

  const { data } = await supabase.auth.getClaims();
  const loggedIn = Boolean(data?.claims);
  const path = request.nextUrl.pathname;

  if (!loggedIn && !PUBLIC_PATHS.some((p) => path.startsWith(p))) {
    const url = request.nextUrl.clone();
    url.pathname = "/login";
    url.search = "";
    return NextResponse.redirect(url);
  }
  if (loggedIn) keepLoginCookiesAlive(request, response);
  return response;
}

/**
 * Safari deletes cookies written by the page's own JavaScript after 7 days
 * without a visit. Cookies the server sets are kept for their whole lifetime.
 * So on every visit the server sets the login cookies again, with 400 days to
 * live, and a member stays logged in over the whole winter.
 */
function keepLoginCookiesAlive(request: NextRequest, response: NextResponse) {
  for (const { name, value } of request.cookies.getAll()) {
    if (!AUTH_COOKIE.test(name) || response.cookies.get(name)) continue;
    response.cookies.set(name, value, {
      path: "/",
      sameSite: "lax",
      httpOnly: false,
      secure: request.nextUrl.protocol === "https:",
      maxAge: COOKIE_MAX_AGE,
    });
  }
}
