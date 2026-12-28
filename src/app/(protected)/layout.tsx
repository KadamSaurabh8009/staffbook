import { Suspense, type ReactNode } from "react";
import AppShell from "@/components/layout/app-shell";
import { requireUser } from "@/lib/supabase/server";

export default function ProtectedLayout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<p role="status" className="p-6 text-center text-sm text-muted">Opening StaffBook...</p>}>
      <AuthorizedShell>{children}</AuthorizedShell>
    </Suspense>
  );
}

async function AuthorizedShell({ children }: { children: ReactNode }) {
  await requireUser();

  return <AppShell>{children}</AppShell>;
}
