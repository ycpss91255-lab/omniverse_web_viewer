import assert from 'node:assert/strict';
import test from 'node:test';
import { parseXvfbScreen } from './tier-b-screen.mjs';

test('parseXvfbScreen parses dimensions, supplies defaults, and rejects malformed values', () => {
  assert.deepEqual(parseXvfbScreen('1280x720'), { width: 1280, height: 720 });
  assert.deepEqual(parseXvfbScreen('1920x1080'), { width: 1920, height: 1080 });
  assert.deepEqual(parseXvfbScreen(undefined), { width: 1280, height: 720 });
  assert.deepEqual(parseXvfbScreen(''), { width: 1280, height: 720 });

  for (const value of ['1280', '1280x', 'axb', '0x720', '1280x720x24']) {
    assert.throws(() => parseXvfbScreen(value), Error, value);
  }
});
