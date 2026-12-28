"use client";

import Link from "next/link";
import { useActionState, useState } from "react";
import { requestReset, resetPassword } from "./actions";

const input = "mt-2 h-12 w-full rounded-xl border border-stone-300 bg-transparent px-4 text-base focus:outline-2 focus:outline-offset-2 focus:outline-red-500 dark:border-stone-600";
const link = "font-semibold text-red-800 underline-offset-4 hover:underline focus-visible:outline-2 dark:text-red-300";

function Password({ name, label }: { name: string; label: string }) {
  const [visible, setVisible] = useState(false);
  return (
    <div>
      <label htmlFor={name} className="font-medium">{label}</label>
      <div className="relative">
        <input id={name} name={name} type={visible ? "text" : "password"}
          autoComplete="new-password" required minLength={12} className={input + " pr-20"} />
        <button type="button" aria-controls={name}
          aria-label={`${visible ? "Hide" : "Show"} ${label.toLowerCase()}`}
          onClick={() => setVisible(!visible)}
          className={link + " absolute bottom-1 right-1 h-10 cursor-pointer rounded-lg px-3"}>
          {visible ? "Hide" : "Show"}
        </button>
      </div>
    </div>
  );
}

const messages: Record<string, string> = {
  email: "Enter a valid email address.",
  weak: "Use at least 12 characters, excluding spaces at either end.",
  mismatch: "The passwords don't match. Please enter them again.",
  invalid: "This link is missing, expired, already used, or couldn't be verified. Open a new link in the browser where you requested it.",
  rejected: "The password couldn't be updated. Request a new link and choose a strong password you haven't used before.",
  revocation: "Your password changed, but we couldn't confirm sign-out. Close this tab and sign in again.",
};

export default function RecoveryForm({ mode }: { mode: "request" | "reset" | "invalid" }) {
  const request = mode === "request";
  const [state, action, pending] = useActionState<string, FormData>(
    request ? requestReset : resetPassword, mode === "invalid" ? "invalid" : "",
  );
  const retry = state === "invalid" || state === "rejected";

  return (
    <div className="space-y-5 text-sm leading-6">
      {state === "requested" ? (
        <p role="status">If the address is eligible, a reset link will arrive by email.
          Open the latest link in this browser on this device.</p>
      ) : retry || state === "revocation" ? (
        <div className="space-y-3">
          <p role="alert">{messages[state]}</p>
          {retry && <Link className={link} href="/forgot-password">Request a new link</Link>}
        </div>
      ) : (
        <form action={action} className="space-y-5">
          {request ? (
            <>
              <p>Enter the owner email address. Open the reset link in this same browser.</p>
              <div>
                <label htmlFor="email" className="font-medium">Email address</label>
                <input id="email" name="email" type="email" autoComplete="email" required className={input} />
              </div>
            </>
          ) : (
            <>
              <p>Use a unique password with at least 12 characters. Submit within five minutes of opening the link.</p>
              <Password name="password" label="New password" />
              <Password name="confirmation" label="Confirm password" />
            </>
          )}
          {state && <p role="alert" className="text-red-800 dark:text-red-300">{messages[state]}</p>}
          <button type="submit" disabled={pending}
            className="h-12 w-full cursor-pointer rounded-xl bg-[#ff907f] text-base font-semibold text-[#421b18] hover:bg-[#ff8270] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-red-500 disabled:cursor-wait disabled:opacity-75">
            {pending ? "Please wait..." : request ? "Send reset link" : "Update password"}
          </button>
        </form>
      )}
      <Link href="/login" className={link + " block text-center"}>Back to sign in</Link>
    </div>
  );
}
