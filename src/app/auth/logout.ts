"use server";

import { redirect, RedirectType } from "next/navigation";
import { activeUser, passwordSubject } from "@/lib/supabase/identity";
import { createClient } from "@/lib/supabase/server";

export async function logout() {
  let unconfirmed = false;
  try {
    const client = await createClient();
    const user = await activeUser(client, await passwordSubject(client));
    if (!user) return "Unable to verify your session. Refresh the page and try again.";

    // Local sign-out clears cookies before Supabase confirms revocation.
    const { error } = await client.auth.signOut({ scope: "local" });
    unconfirmed = Boolean(error);
  } catch {
    return "Logout could not be confirmed. Refresh the page and try again.";
  }

  redirect(unconfirmed ? "/login?logout=unconfirmed" : "/login", RedirectType.replace);
}
