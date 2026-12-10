import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Every page shows live data (sign-ups, scores), so pages are rendered
  // fresh on each request instead of being cached.
  cacheComponents: false,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
