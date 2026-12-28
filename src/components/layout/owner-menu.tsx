"use client";

import Link from "next/link";
import { useEffect, useId, useRef, useState } from "react";
import LogoutButton from "@/app/auth/logout-button";

export default function OwnerMenu() {
  const [open, setOpen] = useState(false);
  const panelId = useId();
  const container = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const settings = useRef<HTMLAnchorElement>(null);

  useEffect(() => {
    if (!open) return;
    settings.current?.focus();

    function closeOutside(event: Event) {
      if (event.target instanceof Node && !container.current?.contains(event.target)) {
        setOpen(false);
      }
    }

    document.addEventListener("pointerdown", closeOutside);
    document.addEventListener("focusin", closeOutside);
    return () => {
      document.removeEventListener("pointerdown", closeOutside);
      document.removeEventListener("focusin", closeOutside);
    };
  }, [open]);

  return (
    <div
      ref={container}
      className="relative"
      onKeyDown={(event) => {
        if (open && event.key === "Escape") {
          setOpen(false);
          trigger.current?.focus();
        }
      }}
    >
      <button
        ref={trigger}
        type="button"
        aria-expanded={open}
        aria-controls={panelId}
        onClick={() => setOpen(!open)}
        className="flex min-h-11 cursor-pointer items-center gap-2 rounded-xl border border-divider px-2 text-sm font-semibold hover:bg-background focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus sm:px-3"
      >
        <svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor"
          strokeWidth="1.8" strokeLinecap="round" className="hidden size-5 min-[360px]:block">
          <circle cx="12" cy="8" r="4" />
          <path d="M4 21a8 7 0 0 1 16 0" />
        </svg>
        Owner
        <svg aria-hidden="true" viewBox="0 0 16 16" fill="none" stroke="currentColor"
          strokeWidth="1.6" className={open ? "size-4 rotate-180" : "size-4"}>
          <path d="m3 6 5 5 5-5" />
        </svg>
      </button>
      {/* Keep LogoutButton mounted for its browser history session check. */}
      <div
        id={panelId}
        hidden={!open}
        className="absolute top-full right-0 z-30 mt-2 max-h-[calc(100dvh-6rem)] w-56 overflow-y-auto rounded-2xl border border-divider bg-surface p-3 text-sm shadow-lg [&_button]:w-full"
      >
        <Link
          ref={settings}
          href="/settings"
          onNavigate={() => {
            setOpen(false);
            trigger.current?.focus();
          }}
          className="mb-2 block rounded-xl px-3 py-3 font-medium hover:bg-background focus-visible:outline-2 focus-visible:outline-focus"
        >
          Settings
        </Link>
        <LogoutButton />
      </div>
    </div>
  );
}
