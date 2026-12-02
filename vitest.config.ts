import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globalSetup: ['elm/test/build.mjs'],
  },
});
