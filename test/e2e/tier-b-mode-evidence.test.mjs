import assert from 'node:assert/strict';
import { mkdtempSync as mkdtemp, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { writeModeEvidence } from './tier-b-mode-evidence.mjs';

const stats = {
  width: 1920,
  height: 1080,
  meanLuma: 152.3,
  maxLuma: 255,
  brightFraction: 0.91,
  patchFraction: 0.12,
  sampled: 8229,
};

const headlessStats = `{
  "width": 1920,
  "height": 1080,
  "meanLuma": 152.3,
  "maxLuma": 255,
  "brightFraction": 0.91,
  "patchFraction": 0.12,
  "sampled": 8229
}`;

const headedStats = {
  mode: 'headed',
  width: 1920,
  height: 1080,
  meanLuma: 152.3,
  maxLuma: 255,
  brightFraction: 0.91,
  patchFraction: 0.12,
  sampled: 8229,
};

function createArtifactDir(t) {
  const tempDir = mkdtemp(join(tmpdir(), 'tier-b-mode-evidence-'));
  t.after(() => rmSync(tempDir, { recursive: true, force: true }));
  return join(tempDir, 'artifacts');
}

test('headless writes the existing stats format and first-frame timing', async (t) => {
  const artifactDir = createArtifactDir(t);
  await writeModeEvidence({ mode: 'headless', artifactDir, stats, elapsedMs: 41250 });

  assert.deepEqual(readdirSync(artifactDir).sort(), [
    'tier-b-first-frame.json',
    'tier-b-frame-stats.json',
  ]);
  const rawStats = readFileSync(join(artifactDir, 'tier-b-frame-stats.json'), 'utf8');
  assert.equal(rawStats, headlessStats);
  const parsedStats = JSON.parse(rawStats);
  assert.deepEqual(parsedStats, stats);
  assert.equal(Object.hasOwn(parsedStats, 'mode'), false);
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'tier-b-first-frame.json'), 'utf8')),
    { mode: 'headless', elapsedMs: 41250 },
  );
});

test('headed writes prefixed stats and first-frame timing with its mode', async (t) => {
  const artifactDir = createArtifactDir(t);
  await writeModeEvidence({ mode: 'headed', artifactDir, stats, elapsedMs: 38700 });

  assert.deepEqual(readdirSync(artifactDir).sort(), [
    'headed-tier-b-first-frame.json',
    'headed-tier-b-frame-stats.json',
  ]);
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-frame-stats.json'), 'utf8')),
    headedStats,
  );
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-first-frame.json'), 'utf8')),
    { mode: 'headed', elapsedMs: 38700 },
  );
});

test('both modes preserve distinct evidence in a shared directory', async (t) => {
  const artifactDir = createArtifactDir(t);
  await writeModeEvidence({ mode: 'headless', artifactDir, stats, elapsedMs: 41250 });
  await writeModeEvidence({ mode: 'headed', artifactDir, stats, elapsedMs: 38700 });

  assert.deepEqual(readdirSync(artifactDir).sort(), [
    'headed-tier-b-first-frame.json',
    'headed-tier-b-frame-stats.json',
    'tier-b-first-frame.json',
    'tier-b-frame-stats.json',
  ]);
  assert.equal(readFileSync(join(artifactDir, 'tier-b-frame-stats.json'), 'utf8'), headlessStats);
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-frame-stats.json'), 'utf8')),
    headedStats,
  );
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'tier-b-first-frame.json'), 'utf8')),
    { mode: 'headless', elapsedMs: 41250 },
  );
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-first-frame.json'), 'utf8')),
    { mode: 'headed', elapsedMs: 38700 },
  );
});

test('unknown modes throw', (t) => {
  const artifactDir = createArtifactDir(t);
  assert.throws(() => writeModeEvidence({ mode: 'both', artifactDir, stats, elapsedMs: 41250 }));
});
