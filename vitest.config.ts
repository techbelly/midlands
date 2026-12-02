import { configDefaults, defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    // The Elm compiler is built once, before any worker asks it anything.
    globalSetup: ['umgeni/test/build.mjs'],
    exclude: [...configDefaults.exclude, '.claude/**', 'site/dist/**', 'notebook/dist/**'],
  },
});
