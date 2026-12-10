// Supabase connection details.
// The key may be called either NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY (new name)
// or NEXT_PUBLIC_SUPABASE_ANON_KEY (old name, used by Vercel's Supabase
// integration). Both work the same way and are safe to expose to the browser.
// NB: Next.js only bakes NEXT_PUBLIC_ variables into browser code when they
// are written out in full like this.
export const SUPABASE_URL = process.env.NEXT_PUBLIC_SUPABASE_URL!;
export const SUPABASE_KEY =
  process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!;
