import { runScenarios } from './gpu-oracle.js';
import { filterScenarios, sampleScenarios } from './gpu-scenarios.js';

await runScenarios([...sampleScenarios, ...filterScenarios], 'samples');
