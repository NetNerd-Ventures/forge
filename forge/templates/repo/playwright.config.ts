import { defineConfig } from '@playwright/test';

// Reads its target from the environment so the same suite runs against local,
// a Vercel preview, or staging. Never hard-code a URL in a spec.
export default defineConfig({
  testDir: './e2e',
  timeout: 30_000,
  use: {
    baseURL: process.env.PLAYWRIGHT_BASE_URL ?? 'http://localhost:3000',
    trace: 'on-first-retry',
  },
  reporter: [['html', { outputFolder: 'playwright-report', open: 'never' }]],
});
