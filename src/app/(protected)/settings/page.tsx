import EmptyState from "@/components/ui/empty-state";
import PageHeader from "@/components/ui/page-header";
import { requireUser } from "@/lib/supabase/server";

export const metadata = { title: "Settings | StaffBook" };

export default async function SettingsPage() {
  await requireUser();

  return (
    <>
      <PageHeader title="Settings" />
      <EmptyState
        title="Account and branches"
        description="Account settings and branch management are not available yet."
      />
    </>
  );
}
