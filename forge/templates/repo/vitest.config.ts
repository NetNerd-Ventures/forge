import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    environment: 'node',
    // e2e/ belongs to Playwright; including it here makes both runners fight.
    include: ['src/**/*.test.ts', 'src/**/*.test.tsx'],
  },
});
