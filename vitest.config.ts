import { configDefaults, defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globalSetup: ['umgeni/test/build.mjs'],
    exclude: [...configDefaults.exclude, '.claude/**', 'site/dist/**', 'notebook/dist/**'],
  },
});
