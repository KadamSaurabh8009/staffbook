import { io } from "next/cache";
import { redirect } from "next/navigation";
import { businessUser, passwordSubject } from "./identity";
import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";

export async function createClient() {
  const cookieStore = await cookies();

  return createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookies: {
        getAll: () => cookieStore.getAll(),
        setAll(updates) {
          try {
            for (const { name, value, options } of updates) {
              cookieStore.set(name, value, options);
            }
          } catch (error) {
            // Server Components have read-only cookies. Proxy persists refreshes.
            if (!(error instanceof Error && error.message.startsWith(
              "Cookies can only be modified in a Server Action or Route Handler",
            ))) {
              throw error;
            }
          }
        },
      },
    },
  );
}

/** Call inside each protected page or operation before accessing private data. */
export async function requireUser() {
  // Supabase checks session and JWT expiry against the current time.
  await io();
  const client = await createClient();
  const subject = await passwordSubject(client).catch(() => null);
  const user = await businessUser(client, subject);
  if (!user) redirect("/login?access=denied");
  return user;
}
