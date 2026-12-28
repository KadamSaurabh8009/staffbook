"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import StaffBookLogo from "@/components/ui/staffbook-logo";
import { navigation } from "./navigation";

const paths = {
  Today: "M6 5h12q2 0 2 2v12q0 2-2 2H6q-2 0-2-2V7q0-2 2-2ZM8 3v4m8-4v4M4 10h16m-11 5 2 2 4-4",
  Sheet: "M5 4h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V6q0-2 2-2ZM3 9h18M3 14h18M9 9v11m6-11v11",
  Employees: "M13 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM2 20a7 6 0 0 1 14 0M16 4a4 4 0 0 1 0 8m2 3q4 1 4 5",
  Summary: "M4 3v16q0 2 2 2h15M9 16v-5m5 5V5m5 11V8",
  Settings: "M3 7h3m5 0h10M3 17h10m5 0h3M11 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0ZM18 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0Z",
};

export default function AppNavigation() {
  const pathname = usePathname();

  return (
    <nav
      aria-label="Main"
      className="fixed inset-x-0 bottom-0 z-20 border-t border-divider bg-surface pb-[env(safe-area-inset-bottom)] lg:inset-y-0 lg:right-auto lg:w-60 lg:overflow-y-auto lg:border-t-0 lg:border-r lg:pb-4"
    >
      <div className="hidden h-20 items-center border-b border-divider px-5 lg:flex">
        <StaffBookLogo />
      </div>
      <ul className="grid grid-cols-[1fr_1fr_1.35fr_1.2fr_1fr] px-1 py-2 sm:grid-cols-5 lg:grid-cols-1 lg:gap-2 lg:px-4 lg:py-6">
        {navigation.map(({ href, label }) => {
          const active = pathname === href || (href !== "/" && pathname.startsWith(href + "/"));
          return (
            <li key={href}>
              <Link
                href={href}
                aria-current={active ? "page" : undefined}
                className={`flex min-h-14 flex-col items-center justify-center gap-1 rounded-xl text-xs focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-focus sm:text-sm lg:min-h-12 lg:flex-row lg:justify-start lg:gap-3 lg:px-4 lg:text-base ${
                  active
                    ? "bg-primary/20 font-semibold text-foreground lg:bg-primary lg:text-on-primary lg:focus-visible:outline-on-primary"
                    : "font-medium text-muted hover:bg-background hover:text-foreground"
                }`}
              >
                <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                  strokeWidth={active ? 2.1 : 1.75} strokeLinecap="round" strokeLinejoin="round"
                  className="size-5 shrink-0">
                  <path d={paths[label]} />
                </svg>
                {label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
