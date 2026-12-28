import { runScenarios } from './gpu-oracle.js';
import { loweringScenarios } from './gpu-scenarios.js';

await runScenarios(loweringScenarios, 'lowering');
