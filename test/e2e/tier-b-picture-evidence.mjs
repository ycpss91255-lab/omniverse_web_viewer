import {join} from 'node:path';
import {writeModeEvidence} from './tier-b-mode-evidence.mjs';

export async function recordPictureEvidence({projectName, capture, display, artifactDir, stats, elapsedMs}) {
  if (projectName !== 'chromium-tier-b-headed' && projectName !== 'chromium-tier-b') {
    throw new Error('Unknown Tier B project');
  }

  const mode = projectName === 'chromium-tier-b-headed' ? 'headed' : 'headless';
  await writeModeEvidence({mode, artifactDir, stats, elapsedMs});
  if (mode === 'headed') {
    await capture({display, outputPath: join(artifactDir, 'headed-tier-b-window.png')});
  }

  return {mode, continueToAttestation: mode === 'headless'};
}
