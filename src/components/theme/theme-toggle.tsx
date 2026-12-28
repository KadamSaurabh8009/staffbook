"use client";

function toggleTheme() {
  const root = document.documentElement;
  const dark = root.dataset.theme
    ? root.dataset.theme === "dark"
    : window.matchMedia("(prefers-color-scheme: dark)").matches;
  const theme = dark ? "light" : "dark";
  root.dataset.theme = theme;
  try {
    localStorage.setItem("staffbook-theme", theme);
  } catch {
    // The selection still applies to this document when storage is blocked.
  }
}

export default function ThemeToggle({ compact = false }: { compact?: boolean }) {
  return (
    <button
      type="button"
      onClick={toggleTheme}
      className="inline-flex min-h-11 min-w-11 justify-center cursor-pointer items-center gap-2 rounded-xl border border-control bg-surface px-3 text-sm font-medium text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus"
    >
      <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor"
        strokeWidth="2" strokeLinecap="round" className="size-4">
        <path className="dark:hidden" d="M21 13A9 9 0 0 1 11 3a9 9 0 1 0 10 10Z" />
        <g className="hidden dark:block">
          <circle cx="12" cy="12" r="4" />
          <path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.4 1.4m11.2 11.2L19 19M5 19l1.4-1.4M17.6 6.4 19 5" />
        </g>
      </svg>
      <span className={compact ? "sr-only" : undefined}>
        <span className="sr-only">Switch to </span>
        <span className="dark:hidden">Dark mode</span>
        <span className="hidden dark:block">Light mode</span>
      </span>
    </button>
  );
}
