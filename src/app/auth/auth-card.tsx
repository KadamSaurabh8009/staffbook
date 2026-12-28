import StaffBookLogo from "@/components/ui/staffbook-logo";
import ThemeToggle from "@/components/theme/theme-toggle";
import type { ReactNode } from "react";

export default function AuthCard({ title, children }: { title: string; children: ReactNode }) {
  return (
    <main className="grid min-h-dvh place-items-center relative bg-background px-4 pt-20 pb-10 font-sans text-foreground">
      <div className="absolute top-3 right-4"><ThemeToggle /></div>
      <div className="w-full max-w-md">
        <header className="mb-8 text-center">
          <StaffBookLogo />
          <p className="mt-3 text-muted">
            Staff &amp; salary management.
          </p>
        </header>
        <section className="rounded-3xl border border-divider bg-surface p-6 shadow-lg shadow-stone-900/5 sm:p-9">
          <h1 className="mb-6 text-2xl font-semibold tracking-tight">{title}</h1>
          {children}
        </section>
      </div>
    </main>
  );
}
