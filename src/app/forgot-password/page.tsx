import AuthCard from "../auth/auth-card";
import RecoveryForm from "../auth/recovery-form";

export const metadata = { title: "Forgot password | StaffBook" };

export default function ForgotPasswordPage() {
  return (
    <AuthCard title="Forgot password?">
      <RecoveryForm mode="request" />
    </AuthCard>
  );
}
