import EmptyState from "@/components/ui/empty-state";
import PageHeader from "@/components/ui/page-header";
import { requireUser } from "@/lib/supabase/server";

export const metadata = { title: "Summary | StaffBook" };

export default async function SummaryPage() {
  await requireUser();

  return (
    <>
      <PageHeader title="Summary" />
      <EmptyState
        title="Salary and payments"
        description="Monthly wage summaries and payment history are not available yet."
      />
    </>
  );
}
