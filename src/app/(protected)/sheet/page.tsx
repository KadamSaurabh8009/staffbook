import EmptyState from "@/components/ui/empty-state";
import PageHeader from "@/components/ui/page-header";
import { requireUser } from "@/lib/supabase/server";

export const metadata = { title: "Sheet | StaffBook" };

export default async function SheetPage() {
  await requireUser();

  return (
    <>
      <PageHeader title="Sheet" />
      <EmptyState
        title="Monthly attendance"
        description="The monthly attendance grid and employee totals are not available yet."
      />
    </>
  );
}
