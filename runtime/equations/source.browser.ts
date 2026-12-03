// Browser twin of source.ts: Nile's definition embedded at bundle time.
// @ts-expect-error text imports resolved by esbuild
import syntax from '../../umgeni/meaning/syntax.mooi';
// @ts-expect-error
import values from '../../umgeni/meaning/values.mooi';
// @ts-expect-error
import nile from '../../umgeni/meaning/nile.mooi';
// @ts-expect-error
import sugar from '../../umgeni/meaning/sugar.mooi';
// @ts-expect-error
import pipelines from '../../umgeni/meaning/pipelines.mooi';
// @ts-expect-error
import streams from '../../umgeni/meaning/streams.mooi';

export const syntaxSource: string = syntax;
export const valuesSource: string = values;
export const nileSource: string = nile;
export const sugarSource: string = sugar;
export const pipelinesSource: string = pipelines;
export const streamsSource: string = streams;
