import type { SupabaseClient } from "@supabase/supabase-js";

async function verifiedSubject(client: SupabaseClient, method: "password" | "recovery") {
  const { data, error } = await client.auth.getClaims();
  const claims = data?.claims;
  if (error || !claims?.sub || !claims.session_id || claims.role !== "authenticated" ||
      claims.is_anonymous !== false) {
    return null;
  }
  // Require a nonempty, uniform history of exactly the intended method.
  const methods: unknown = claims.amr;
  if (!Array.isArray(methods) || !methods.length) return null;
  const strings = methods.every((entry) => entry === method);
  const objects = methods.every((entry) =>
    entry !== null && typeof entry === "object" && !Array.isArray(entry) &&
    entry.method === method &&
    (!("timestamp" in entry) || (Number.isSafeInteger(entry.timestamp) && entry.timestamp > 0)),
  );
  return strings || objects ? claims.sub : null;
}

export function passwordSubject(client: SupabaseClient) {
  return verifiedSubject(client, "password");
}

export async function activeUser(client: SupabaseClient, subject: string | null) {
  if (!subject) return null;
  const { data, error } = await client.auth.getUser();
  return !error && data.user?.id === subject && !data.user.is_anonymous
    ? data.user
    : null;
}

export async function businessUser(client: SupabaseClient, subject: string | null) {
  try {
    const user = await activeUser(client, subject);
    if (!user) return null;
    const { data, error } = await client.rpc("staffbook_can_access_business");
    return !error && data === true ? user : null;
  } catch {
    return null;
  }
}

// Only called after the isolated PKCE exchange and PASSWORD_RECOVERY event.
export async function recoveryOwner(client: SupabaseClient, expected: string) {
  const subject = await verifiedSubject(client, "recovery");
  if (!subject || subject !== expected || !(await activeUser(client, subject))) return false;
  const { data, error } = await client.rpc("staffbook_is_owner_identity");
  return !error && data === true;
}
