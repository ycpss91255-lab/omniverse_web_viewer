import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { judgeInboundVideo } from './tier-b-webrtc-stats.mjs';
import * as stats from './tier-b-webrtc-stats.mjs';

const THRESHOLDS = JSON.parse(
  readFileSync(new URL('../../script/ci/visual_thresholds.json', import.meta.url), 'utf8'),
);

test('judgeInboundVideo rejects a window whose framesDecoded stays at 41 while packetsReceived grows', () => {
  const video = {
    id: 'IT01V3333',
    type: 'inbound-rtp',
    kind: 'video',
    framesDecoded: 41,
    packetsReceived: 900,
    packetsLost: 0,
  };
  const before = [['IT01V3333', video]];
  const after = [['IT01V3333', { ...video, packetsReceived: 950 }]];

  const verdict = judgeInboundVideo(before, after, THRESHOLDS);
  assert.equal(verdict.ok, false);
  assert.equal(verdict.framesDecodedDelta, 0);
});

test('runStatsWindow samples twice, waits the configured window between them, writes evidence, and fails a frozen 41 to 41 stream', async () => {
  const video = {
    id: 'IT01V3333',
    type: 'inbound-rtp',
    kind: 'video',
    framesDecoded: 41,
    packetsReceived: 900,
    packetsLost: 0,
  };
  const before = [['IT01V3333', video]];
  const after = [['IT01V3333', { ...video, packetsReceived: 950 }]];
  const samples = [before, after];
  const calls = [];
  let evidence = null;

  const sample = async () => {
    calls.push('sample');
    return samples.shift();
  };
  const wait = async (ms) => {
    calls.push('wait:' + ms);
  };
  const writeEvidence = (value) => {
    calls.push('write');
    evidence = value;
  };

  const verdict = await stats.runStatsWindow({ sample, wait, writeEvidence, thresholds: THRESHOLDS });

  assert.deepEqual(calls, ['sample', 'wait:5000', 'sample', 'write']);
  assert.equal(verdict.ok, false);
  assert.equal(verdict.framesDecodedDelta, 0);
  assert.notEqual(evidence, null);
  assert.equal(evidence.verdict.ok, false);
  assert.deepEqual(evidence.before, before);
  assert.deepEqual(evidence.after, after);
});
