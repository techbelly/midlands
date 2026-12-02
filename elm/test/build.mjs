// Before any test: the Elm compiler built, once, for every worker to load.
import { build, hasElm } from '../umgeni.mjs';

export default function setup() {
  if (hasElm) build();
}
