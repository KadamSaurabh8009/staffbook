import EmptyState from "@/components/ui/empty-state";
import PageHeader from "@/components/ui/page-header";
import { requireUser } from "@/lib/supabase/server";

export const metadata = { title: "Today | StaffBook" };

export default async function TodayPage() {
  await requireUser();

  return (
    <>
      <PageHeader title="Today" />
      <EmptyState
        title="Daily attendance"
        description="Marking attendance and reviewing daily totals are not available yet."
      />
    </>
  );
}
