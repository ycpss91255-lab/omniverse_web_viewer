import {join} from 'node:path';
import {writeModeEvidence} from './tier-b-mode-evidence.mjs';

export async function recordPictureEvidence({projectName, capture, display, artifactDir, stats, elapsedMs}) {
  if (projectName !== 'chromium-tier-b-headed' && projectName !== 'chromium-tier-b') {
    throw new Error('Unknown Tier B project');
  }

  const mode = projectName === 'chromium-tier-b-headed' ? 'headed' : 'headless';
  await writeModeEvidence({mode, artifactDir, stats, elapsedMs});
  if (mode === 'headed') {
    try {
      await capture({display, outputPath: join(artifactDir, 'headed-tier-b-window.png')});
    } catch (error) {
      return {mode: 'headed', continueToAttestation: false, windowCaptured: false, captureError: error.message};
    }
  }

  return {mode, continueToAttestation: mode === 'headless'};
}
