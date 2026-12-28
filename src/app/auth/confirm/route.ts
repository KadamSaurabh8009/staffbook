import { NextRequest, NextResponse } from "next/server";
import { cookieOptions, pendingCode, verifier } from "@/lib/supabase/recovery";

export function GET(request: NextRequest) {
  const params = request.nextUrl.searchParams;
  const code = params.get("code");
  const response = new NextResponse(null, {
    status: 303,
    headers: {
      Location: "/reset-password",
      "Cache-Control": "private, no-store",
      "Referrer-Policy": "no-referrer",
    },
  });

  // Defer the one-time exchange until submission so no reusable session
  // needs to be handed to the browser. Discard any previous pending link.
  if (request.cookies.has(verifier) && code && /^[\w.-]{1,512}$/.test(code)
      && params.getAll("code").length === 1 && !params.has("error")
      && !params.has("error_code")) {
    response.cookies.set(pendingCode, code, { ...cookieOptions, maxAge: 300 });
  } else {
    response.cookies.delete(pendingCode);
  }
  return response;
}
