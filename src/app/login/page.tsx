import { Suspense } from "react";
import AuthCard from "../auth/auth-card";
import type { Metadata } from "next";
import LoginForm from "./login-form";
import LogoutButton from "../auth/logout-button";

export const metadata: Metadata = {
  title: "Owner sign in | StaffBook",
  description: "Sign in to StaffBook to manage staff and salaries.",
};

async function AuthNotice({ searchParams }: PageProps<"/login">) {
  const params = await searchParams;
  if (params.access === "denied") {
    return (
      <div className="mb-5 space-y-3 text-sm">
        <p role="alert">We could not verify access. Sign out or try signing in again.</p>
        <LogoutButton />
      </div>
    );
  }
  if (params.logout === "unconfirmed") {
    return (
      <p role="alert" className="mb-5 rounded-xl bg-amber-50 p-3 text-sm text-amber-950">
        We could not confirm that Supabase ended this session. Close any other
        StaffBook tabs on this device before leaving it unattended.
      </p>
    );
  }
  if (params.reset !== "success") return null;
  return (
    <p role="status" className="mb-5 rounded-xl bg-emerald-50 p-3 text-sm text-emerald-900">
      Password updated. Sign in with your new password.
    </p>
  );
}

export default function LoginPage(props: PageProps<"/login">) {
  return (
    <AuthCard title="Owner sign in">
      <Suspense fallback={null}>
        <AuthNotice {...props} />
      </Suspense>
      <LoginForm />
    </AuthCard>
  );
}
