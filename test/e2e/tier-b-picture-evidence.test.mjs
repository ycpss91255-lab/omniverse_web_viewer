import assert from 'node:assert/strict';
import { mkdtempSync as mkdtemp, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { recordPictureEvidence } from './tier-b-picture-evidence.mjs';

const STATS = {
  width: 1920,
  height: 1080,
  meanLuma: 152.3,
  maxLuma: 255,
  brightFraction: 0.97,
  patchFraction: 0.12,
  sampled: 3000,
};

function createArtifactDir(t) {
  const tempDir = mkdtemp(join(tmpdir(), 'tier-b-picture-evidence-'));
  t.after(() => rmSync(tempDir, { recursive: true, force: true }));
  return tempDir;
}

test('the headed project captures the window and stops before attestation, the headless project does not', async (t) => {
  const headedDir = createArtifactDir(t);
  const headedCaptures = [];
  const headed = await recordPictureEvidence({
    projectName: 'chromium-tier-b-headed',
    capture: async ({ display, outputPath }) => {
      headedCaptures.push({ display, outputPath });
      writeFileSync(outputPath, 'png');
    },
    display: ':99',
    artifactDir: headedDir,
    stats: STATS,
    elapsedMs: 4321,
  });

  assert.deepEqual(headed, { mode: 'headed', continueToAttestation: false });
  assert.deepEqual(headedCaptures, [
    { display: ':99', outputPath: join(headedDir, 'headed-tier-b-window.png') },
  ]);
  assert.deepEqual(readdirSync(headedDir).sort(), [
    'headed-tier-b-first-frame.json',
    'headed-tier-b-frame-stats.json',
    'headed-tier-b-window.png',
  ]);
  assert.deepEqual(
    JSON.parse(readFileSync(join(headedDir, 'headed-tier-b-first-frame.json'), 'utf8')),
    { mode: 'headed', elapsedMs: 4321 },
  );

  const headlessDir = createArtifactDir(t);
  const headlessCaptures = [];
  const headless = await recordPictureEvidence({
    projectName: 'chromium-tier-b',
    capture: async (call) => {
      headlessCaptures.push(call);
    },
    display: ':99',
    artifactDir: headlessDir,
    stats: STATS,
    elapsedMs: 1234,
  });

  assert.deepEqual(headless, { mode: 'headless', continueToAttestation: true });
  assert.deepEqual(headlessCaptures, []);
  assert.deepEqual(readdirSync(headlessDir).sort(), [
    'tier-b-first-frame.json',
    'tier-b-frame-stats.json',
  ]);
  assert.deepEqual(
    JSON.parse(readFileSync(join(headlessDir, 'tier-b-frame-stats.json'), 'utf8')),
    STATS,
  );
});

test('an unknown project name is rejected instead of defaulting to a mode', async (t) => {
  await assert.rejects(
    recordPictureEvidence({
      projectName: 'chromium',
      capture: async () => {},
      display: ':99',
      artifactDir: createArtifactDir(t),
      stats: STATS,
      elapsedMs: 1,
    }),
    /Unknown Tier B project/,
  );
});

test('a failed headed window capture is recorded as windowCaptured false instead of aborting the run', async (t) => {
  const headedDir = createArtifactDir(t);
  const headed = await recordPictureEvidence({
    projectName: 'chromium-tier-b-headed',
    capture: async () => {
      throw new Error('import failed: no display');
    },
    display: ':99',
    artifactDir: headedDir,
    stats: STATS,
    elapsedMs: 4321,
  });

  assert.deepEqual(headed, {
    mode: 'headed',
    continueToAttestation: false,
    windowCaptured: false,
    captureError: 'import failed: no display',
  });
  assert.deepEqual(readdirSync(headedDir).sort(), [
    'headed-tier-b-first-frame.json',
    'headed-tier-b-frame-stats.json',
  ]);
  assert.deepEqual(
    JSON.parse(readFileSync(join(headedDir, 'headed-tier-b-first-frame.json'), 'utf8')),
    { mode: 'headed', elapsedMs: 4321 },
  );
});
