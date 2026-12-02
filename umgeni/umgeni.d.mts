// What umgeni/umgeni.mjs offers a TypeScript host.
export const hasElm: boolean;
export function build(): void;
export function compiledSource(): string;
// The answer to a request (umgeni/src/Main.elm lists them); throws an Error
// saying why if there is none.
export function ask(request: object): any;
