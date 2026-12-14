import assert from 'node:assert/strict';
import { mkdtempSync as mkdtemp, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { captureStatusEvidence } from './tier-b-status-evidence.mjs';

const PNG_SIGNATURE = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

function pngHeader(width, height) {
  const ihdr = Buffer.alloc(25);
  ihdr.writeUInt32BE(13, 0);
  ihdr.write('IHDR', 4, 'ascii');
  ihdr.writeUInt32BE(width, 8);
  ihdr.writeUInt32BE(height, 12);
  return Buffer.concat([PNG_SIGNATURE, ihdr]);
}

function fakePage(statusText, visible) {
  return {
    locator(selector) {
      assert.equal(selector, '#stream-status');
      return {
        isVisible: async () => visible,
        textContent: async () => statusText,
      };
    },
  };
}

function createArtifactDir(t) {
  const tempDir = mkdtemp(join(tmpdir(), 'tier-b-status-evidence-'));
  t.after(() => rmSync(tempDir, { recursive: true, force: true }));
  return tempDir;
}

test('visible status is captured with its DOM text and PNG size matching the screen', async (t) => {
  const artifactDir = createArtifactDir(t);
  const captureCalls = [];
  const capture = async ({ display, outputPath }) => {
    captureCalls.push({ display, outputPath });
    writeFileSync(outputPath, pngHeader(1280, 720));
  };

  const evidence = await captureStatusEvidence({
    page: fakePage('Connecting to stream...', true),
    capture,
    display: ':99',
    artifactDir,
    screen: { width: 1280, height: 720 },
  });

  assert.deepEqual(captureCalls, [
    { display: ':99', outputPath: join(artifactDir, 'headed-tier-b-window-status.png') },
  ]);
  const expected = {
    mode: 'headed',
    statusCaptured: true,
    statusText: 'Connecting to stream...',
    width: 1280,
    height: 720,
    screenMatches: true,
  };
  assert.deepEqual(evidence, expected);
  assert.deepEqual(readdirSync(artifactDir).sort(), [
    'headed-tier-b-window-status.json',
    'headed-tier-b-window-status.png',
  ]);
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-window-status.json'), 'utf8')),
    expected,
  );
});

test('a failed window capture is recorded as statusCaptured false instead of aborting the headed run', async (t) => {
  const artifactDir = createArtifactDir(t);
  const capture = async () => {
    throw new Error('import failed: no display');
  };

  const evidence = await captureStatusEvidence({
    page: fakePage('Connecting to stream...', true),
    capture,
    display: ':99',
    artifactDir,
    screen: { width: 1280, height: 720 },
  });

  const expected = {
    mode: 'headed',
    statusCaptured: false,
    statusText: '',
    width: null,
    height: null,
    screenMatches: false,
    captureError: 'import failed: no display',
  };
  assert.deepEqual(evidence, expected);
  assert.deepEqual(readdirSync(artifactDir), ['headed-tier-b-window-status.json']);
  assert.deepEqual(
    JSON.parse(readFileSync(join(artifactDir, 'headed-tier-b-window-status.json'), 'utf8')),
    expected,
  );
});
