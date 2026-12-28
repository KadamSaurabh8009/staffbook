import { Suspense } from "react";
import { cookies } from "next/headers";
import { pendingCode, verifier } from "@/lib/supabase/recovery";
import AuthCard from "../auth/auth-card";
import RecoveryForm from "../auth/recovery-form";

export const metadata = { title: "Reset password | StaffBook" };

async function ResetForm() {
  const jar = await cookies();
  if (!jar.has(pendingCode) || !jar.has(verifier)) return <RecoveryForm mode="invalid" />;
  return <RecoveryForm mode="reset" />;
}

export default function ResetPasswordPage() {
  return (
    <AuthCard title="Reset password">
      <Suspense fallback={<p role="status">Loading reset form...</p>}>
        <ResetForm />
      </Suspense>
    </AuthCard>
  );
}
