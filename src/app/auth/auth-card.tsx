import type { ReactNode } from "react";

export default function AuthCard({ title, children }: { title: string; children: ReactNode }) {
  return (
    <main className="grid min-h-dvh place-items-center bg-[#fcf8f6] px-4 py-10 font-sans text-stone-900 dark:bg-stone-950 dark:text-stone-50">
      <div className="w-full max-w-md">
        <header className="mb-8 text-center">
          <div className="flex items-center justify-center gap-3">
            <svg aria-hidden="true" viewBox="0 0 40 40" className="size-11">
              <rect width="40" height="40" rx="12" fill="#ff907f" />
              <g fill="none" stroke="#50211e" strokeLinecap="round" strokeWidth="2">
                <rect x="11" y="9" width="19" height="23" rx="3" />
                <path d="M9 15h4m-4 6h4m-4 6h4m4-7 3 3 6-6" />
              </g>
            </svg>
            <span className="text-3xl font-bold tracking-tight">StaffBook</span>
          </div>
          <p className="mt-3 text-stone-600 dark:text-stone-300">
            Staff &amp; salary management.
          </p>
        </header>
        <section className="rounded-3xl border border-stone-200 bg-white p-6 shadow-lg shadow-stone-900/5 sm:p-9 dark:border-stone-800 dark:bg-stone-900">
          <h1 className="mb-6 text-2xl font-semibold tracking-tight">{title}</h1>
          {children}
        </section>
      </div>
    </main>
  );
}
