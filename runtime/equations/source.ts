// Nile's definition, in mooi, read from disk under node. Browser bundles swap
// in source.browser.ts, which embeds the same files.
import { readFileSync } from 'node:fs';

const read = (f: string) => readFileSync(new URL(f, import.meta.url), 'utf8');
export const syntaxSource = read('../../umgeni/meaning/syntax.mooi');
export const valuesSource = read('../../umgeni/meaning/values.mooi');
export const nileSource = read('../../umgeni/meaning/nile.mooi');
export const sugarSource = read('../../umgeni/meaning/sugar.mooi');
export const pipelinesSource = read('../../umgeni/meaning/pipelines.mooi');
export const streamsSource = read('../../umgeni/meaning/streams.mooi');
