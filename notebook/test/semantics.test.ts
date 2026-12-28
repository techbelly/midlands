import { describe } from 'vitest';
import { agree } from '../../umgeni/test/agree.js';
import { librarySourceTexts } from '../src/sources.js';

describe('interpreter ≡ compiler, kernel by kernel: text + RasterizeParallel', () => agree(librarySourceTexts('notebook/nl/text.nl-lib')));
const vectorAndPaint = [...new Set([...librarySourceTexts('notebook/nl/vector.nl-lib'), ...librarySourceTexts('notebook/nl/paint.nl-lib')])];
describe('interpreter ≡ compiler, kernel by kernel: vector (tiger, strokes, the Cairo samples) + paint', () => agree(vectorAndPaint));
