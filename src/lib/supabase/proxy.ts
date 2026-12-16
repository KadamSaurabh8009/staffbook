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

  // Refresh only. Protected operations must verify identity independently.
  await supabase.auth.getClaims();

  const response = NextResponse.next({ request, headers: cacheHeaders });
  for (const { name, value, options } of pending) {
    response.cookies.set(name, value, options);
  }
  return response;
}
