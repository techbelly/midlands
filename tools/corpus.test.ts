import { describe, expect, it } from 'vitest';
import { corpus, hashOf, recorded } from './corpus-sources.js';

describe('the corpus generates what was recorded in tools/corpus.json', () => {
  const hashes = recorded();
  const libraries = corpus();
  it('records exactly the corpus', () => {
    expect(Object.keys(hashes).sort()).toEqual(libraries.map(([name]) => name).sort());
  });
  for (const [name, generate] of libraries) {
    it(name, () => {
      expect(hashOf(generate()), `${name} moved: diff two runs of npm run corpus -- --out <dir> to see how; -- --record once it is meant`).toBe(hashes[name]);
    });
  }
});
