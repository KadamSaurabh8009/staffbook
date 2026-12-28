import { businessUser, passwordSubject } from "./identity";
import { createServerClient, type CookieOptions } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";

export async function updateSession(request: NextRequest) {
  // Collect all writes before forwarding the updated request to Next.js.
  const pending: { name: string; value: string; options: CookieOptions }[] = [];
  const cacheHeaders = new Headers();
  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll(updates, headers) {
          for (const cookie of updates) {
            request.cookies.set(cookie.name, cookie.value);
            pending.push(cookie);
          }
          for (const [name, value] of Object.entries(headers)) {
            cacheHeaders.set(name, value);
          }
        },
      },
    },
  );

  const subject = await passwordSubject(supabase).catch(() => null);
  const path = request.nextUrl.pathname;
  const recovery = ["/forgot-password", "/reset-password", "/auth/confirm"].includes(path);
  let destination: string | undefined;
  if (path === "/login") {
    // A denial stays on login even if the next RPC transiently succeeds.
    if (request.method === "GET" && request.nextUrl.searchParams.get("access") !== "denied" &&
        await businessUser(supabase, subject)) destination = "/";
  } else if (!recovery && !(await businessUser(supabase, subject))) {
    destination = subject ? "/login?access=denied" : "/login";
  }

  const response = destination
    ? NextResponse.redirect(new URL(destination, request.url), 303)
    : NextResponse.next({ request, headers: cacheHeaders });
  if (destination) {
    response.headers.set("Cache-Control", "private, no-store");
    cacheHeaders.forEach((value, name) => response.headers.set(name, value));
  }
  for (const { name, value, options } of pending) {
    response.cookies.set(name, value, options);
  }
  return response;
}
