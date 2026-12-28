import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Keep recovery codes and form arguments out of development logs.
  logging: {
    incomingRequests: { ignore: [/\/auth\/confirm/] },
    serverFunctions: false,
  },
  cacheComponents: true,
  partialPrefetching: true,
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
