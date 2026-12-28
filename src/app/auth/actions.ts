"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { recoveryOwner } from "@/lib/supabase/identity";
import { pendingCode, recoveryClient, verifier } from "@/lib/supabase/recovery";

export async function requestReset(_: string, form: FormData) {
  const email = String(form.get("email") ?? "").trim();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return "email";

  const jar = await cookies();
  jar.delete(pendingCode);
  jar.delete(verifier);
  try {
    const { auth } = await recoveryClient();
    await auth.resetPasswordForEmail(email, {
      redirectTo: "http://localhost:3001/auth/confirm",
    });
  } catch {
    // Keep the response identical for provider and network failures.
  }
  return "requested";
}

export async function resetPassword(_: string, form: FormData) {
  const jar = await cookies();
  const code = jar.get(pendingCode)?.value;
  if (!code || !jar.has(verifier)) return "invalid";

  const password = form.get("password");
  if (typeof password !== "string" || password.trim().length < 12) return "weak";
  if (password !== form.get("confirmation")) return "mismatch";

  const client = await recoveryClient();
  const { auth } = client;
  let recovery = false;
  const { data: { subscription } } = auth.onAuthStateChange((event) => {
    if (event === "PASSWORD_RECOVERY") recovery = true;
  });

  let updated = false;
  let signedOut = false;
  try {
    const { data, error } = await auth.exchangeCodeForSession(code);
    if (error || !data.session || !recovery) return "invalid";
    if (!(await recoveryOwner(client, data.user.id))) return "invalid";

    const result = await auth.updateUser({ password });
    if (result.error) return "rejected";
    updated = true;
  } catch {
    return "invalid";
  } finally {
    subscription.unsubscribe();
    jar.delete(pendingCode);
    jar.delete(verifier);
    try {
      signedOut = !(await auth.signOut({ scope: "local" })).error;
    } catch {
      // No session tokens were persisted. Report failed revocation separately.
    }
  }
  if (updated && !signedOut) return "revocation";
  redirect("/login?reset=success");
}
