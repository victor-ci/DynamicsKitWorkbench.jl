import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    environment: 'node',
    include: ['src/frontend/__tests__/**/*.test.ts'],
  },
});

