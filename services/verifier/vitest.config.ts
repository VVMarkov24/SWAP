import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    include: ["test/**/*.test.ts"],
    // The suite must never reach the network or spend money.
    env: { ANTHROPIC_API_KEY: "" },
    testTimeout: 20_000,
  },
});
