import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";

export const verifier = "staffbook-recovery-code-verifier";
export const pendingCode = "staffbook-recovery-code";
export const cookieOptions = {
  httpOnly: true,
  sameSite: "lax",
  path: "/",
  secure: process.env.NODE_ENV === "production",
} as const;

// Keep recovery separate from ordinary logins. Only the verifier crosses requests.
// The exchanged session stays in this client's storage until local sign-out.
export async function recoveryClient() {
  const jar = await cookies();
  return createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookieOptions: { name: "staffbook-recovery" },
      cookies: {
        getAll: () => jar.getAll(verifier),
        setAll(updates) {
          for (const { name, value } of updates) {
            if (name !== verifier) continue;
            if (value) jar.set(name, value, { ...cookieOptions, maxAge: 3600 });
            else jar.delete(name);
          }
        },
      },
    },
  );
}
