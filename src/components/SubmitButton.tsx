"use client";

import { useFormStatus } from "react-dom";

/** A submit button that shows a spinner while the form is being sent. */
export function SubmitButton({
  children,
  className = "",
  name,
  value,
  variant = "primary",
}: {
  children: React.ReactNode;
  className?: string;
  name?: string;
  value?: string;
  variant?: "primary" | "secondary" | "ghost";
}) {
  const { pending, data } = useFormStatus();
  // When several buttons share a form, only spin the one that was pressed
  const mine = pending && (!name || data?.get(name) === value);
  const styles = {
    primary: "bg-green-800 text-white hover:bg-green-900",
    secondary: "bg-white text-green-900 border border-green-800 hover:bg-green-50",
    ghost: "text-green-900 underline",
  }[variant];
  return (
    <button
      type="submit"
      name={name}
      value={value}
      disabled={pending}
      className={`inline-flex items-center justify-center gap-2 rounded-xl px-4 py-3 font-semibold transition active:scale-[0.97] disabled:opacity-60 ${styles} ${className}`}
    >
      {mine && (
        <span className="h-4 w-4 shrink-0 animate-spin rounded-full border-2 border-current border-t-transparent" aria-hidden />
      )}
      {children}
    </button>
  );
}
