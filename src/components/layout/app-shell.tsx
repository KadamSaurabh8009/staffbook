import type { ReactNode } from "react";
import AppHeader from "./app-header";
import AppNavigation from "./app-navigation";

export default function AppShell({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-dvh lg:pl-60">
      <a
        href="#content"
        className="sr-only focus:not-sr-only focus:fixed focus:top-2 focus:left-2 focus:z-30 focus:rounded-lg focus:bg-surface focus:p-3 focus:outline-2 focus:outline-focus"
      >
        Skip to content
      </a>
      <AppNavigation />
      <AppHeader />
      <main
        id="content"
        tabIndex={-1}
        className="min-w-0 space-y-5 sm:space-y-6 px-4 pt-5 pb-[calc(6rem+env(safe-area-inset-bottom))] sm:px-6 sm:pt-6 lg:p-8"
      >
        {children}
      </main>
    </div>
  );
}
