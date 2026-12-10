"use client";

import { useFormStatus } from "react-dom";

/** A submit button that shows it is busy while the form is being sent. */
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
  const { pending } = useFormStatus();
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
      className={`rounded-xl px-4 py-3 font-semibold transition disabled:opacity-50 ${styles} ${className}`}
    >
      {children}
    </button>
  );
}
