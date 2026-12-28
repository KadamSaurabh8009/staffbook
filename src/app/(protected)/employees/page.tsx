import EmptyState from "@/components/ui/empty-state";
import PageHeader from "@/components/ui/page-header";
import { requireUser } from "@/lib/supabase/server";

export const metadata = { title: "Employees | StaffBook" };

export default async function EmployeesPage() {
  await requireUser();

  return (
    <>
      <PageHeader title="Employees" />
      <EmptyState
        title="Employee directory"
        description="Adding employees and managing their records are not available yet."
      />
    </>
  );
}
