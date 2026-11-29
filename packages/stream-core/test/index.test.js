// Unit tests for the stream-core barrel (node --test).
// `src/index.js` is the entry the apps import as `stream-core`; it is also a
// file the coverage gate (#85) only counts when a test loads it, so it is
// tested here rather than left out of the denominator.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as barrel from '../src/index.js';
import { buildStreamConfig } from '../src/buildStreamConfig.js';
import { buildStreamProps, connectStream } from '../src/connectStream.js';
import { describeStreamError } from '../src/describeStreamError.js';

test('the barrel exports exactly the public kernel surface', () => {
  assert.deepEqual(Object.keys(barrel).sort(), [
    'buildStreamConfig',
    'buildStreamProps',
    'connectStream',
    'describeStreamError',
  ]);
});

test('each barrel export is the module implementation, not a copy', () => {
  assert.equal(barrel.buildStreamConfig, buildStreamConfig);
  assert.equal(barrel.buildStreamProps, buildStreamProps);
  assert.equal(barrel.connectStream, connectStream);
  assert.equal(barrel.describeStreamError, describeStreamError);
});
