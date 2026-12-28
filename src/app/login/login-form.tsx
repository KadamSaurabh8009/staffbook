"use client";

import Link from "next/link";
import { useRef, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";
import { businessUser, passwordSubject } from "@/lib/supabase/identity";

const inputStyle =
  "mt-2 h-12 w-full rounded-xl border border-stone-300 bg-transparent px-4 text-base focus:border-red-500 focus:outline-2 focus:outline-offset-2 focus:outline-red-500 dark:border-stone-600";

function signInError(status?: number, code?: string) {
  if (status === 429) return "Too many attempts. Please wait a few minutes and try again.";
  if (code === "invalid_credentials" || status === 400) {
    return "Check your email and password and try again.";
  }
  return "We couldn't sign you in. Please try again in a moment.";
}

export default function LoginForm() {
  const [visible, setVisible] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const submitting = useRef(false);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (submitting.current) return;

    const fields = new FormData(event.currentTarget);
    submitting.current = true;
    setLoading(true);
    setError("");

    try {
      const client = createClient();
      const { error } = await client.auth.signInWithPassword({
        email: String(fields.get("email")).trim(),
        password: String(fields.get("password")),
      });
      if (!error) {
        const subject = await passwordSubject(client).catch(() => null);
        const user = await businessUser(client, subject);
        window.location.replace(user ? "/" : "/login?access=denied");
        return;
      }
      setError(signInError(error.status, error.code));
    } catch {
      setError("Unable to sign in. Check your connection and try again.");
    }

    submitting.current = false;
    setLoading(false);
  }

  return (
    <form method="post" onSubmit={handleSubmit} className="space-y-5">
      <div>
        <label htmlFor="email" className="text-sm font-medium">Email address</label>
        <input
          id="email"
          name="email"
          type="email"
          autoComplete="username"
          required
          readOnly={loading}
          className={inputStyle}
        />
      </div>
      <div>
        <label htmlFor="password" className="text-sm font-medium">Password</label>
        <div className="relative">
          <input
            id="password"
            name="password"
            type={visible ? "text" : "password"}
            autoComplete="current-password"
            required
            readOnly={loading}
            className={inputStyle + " pr-20"}
          />
          <button
            type="button"
            aria-controls="password"
            aria-label={visible ? "Hide password" : "Show password"}
            onClick={() => setVisible(!visible)}
            className="absolute right-1 bottom-1 h-10 cursor-pointer rounded-lg px-3 text-sm font-semibold text-red-800 hover:bg-red-50 focus-visible:outline-2 focus-visible:outline-red-500 dark:text-red-300 dark:hover:bg-stone-800"
          >
            {visible ? "Hide" : "Show"}
          </button>
        </div>
      </div>
      {error && (
        <p role="alert" className="text-sm text-red-800 dark:text-red-300">{error}</p>
      )}
      <button
        type="submit"
        disabled={loading}
        className="mt-2 h-12 w-full cursor-pointer rounded-xl bg-[#ff907f] font-semibold text-[#421b18] hover:bg-[#ff8270] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-red-500 disabled:cursor-wait disabled:opacity-75"
      >
        {loading ? "Signing in..." : "Sign in"}
      </button>
      <Link href="/forgot-password" className="block text-center text-sm font-semibold text-red-800 hover:underline focus-visible:outline-2 dark:text-red-300">
        Forgot password?
      </Link>
    </form>
  );
}
