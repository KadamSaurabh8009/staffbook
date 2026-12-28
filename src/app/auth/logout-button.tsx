"use client";

import { useActionState, useEffect } from "react";
import { logout } from "./logout";

export default function LogoutButton() {
  const [error, action, pending] = useActionState(logout, null);

  useEffect(() => {
    // A browser history snapshot can bypass the server's route checks.
    function recheckSession(event: PageTransitionEvent) {
      if (event.persisted) window.location.reload();
    }
    window.addEventListener("pageshow", recheckSession);
    return () => window.removeEventListener("pageshow", recheckSession);
  }, []);

  return (
    <form action={action} className="space-y-2">
      <button
        type="submit"
        disabled={pending}
        className="cursor-pointer rounded-xl bg-[#ff907f] px-5 py-3 font-semibold text-[#421b18] focus-visible:outline-2 focus-visible:outline-offset-4 disabled:cursor-wait disabled:opacity-70"
      >
        {pending ? "Logging out..." : "Logout"}
      </button>
      {error && <p role="alert" className="text-sm text-red-700 dark:text-red-300">{error}</p>}
    </form>
  );
}
