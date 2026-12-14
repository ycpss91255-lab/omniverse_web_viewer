import {mkdir, writeFile} from 'node:fs/promises';
import {join} from 'node:path';

export function writeModeEvidence({mode, artifactDir, stats, elapsedMs}) {
  if (mode !== 'headless' && mode !== 'headed') {
    throw new Error('Unknown Tier B evidence mode');
  }

  const prefix = mode === 'headed' ? 'headed-' : '';
  const frameStats = mode === 'headed' ? {mode, ...stats} : stats;
  return mkdir(artifactDir, {recursive: true}).then(() => Promise.all([
    writeFile(join(artifactDir, `${prefix}tier-b-frame-stats.json`),
        JSON.stringify(frameStats, null, 2)),
    writeFile(join(artifactDir, `${prefix}tier-b-first-frame.json`),
        JSON.stringify({mode, elapsedMs}, null, 2)),
  ]));
}
