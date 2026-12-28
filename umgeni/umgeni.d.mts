export const hasElm: boolean;
export function build(): void;
export function compiledSource(): string;
// The answer to a request; throws an Error saying why if there is none.
export function ask(request: object): any;
