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

test('judgeInboundVideo fails when freezeCount rises 7 to 8 during a decoding window and passes when it stays at 7', () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41, freezeCount: 7 };
  const before = [['IT01V3333', video]];
  const frozen = [['IT01V3333', { ...video, framesDecoded: 42, freezeCount: 8 }]];
  const steady = [['IT01V3333', { ...video, framesDecoded: 42, freezeCount: 7 }]];

  const failed = judgeInboundVideo(before, frozen, THRESHOLDS);
  assert.equal(failed.ok, false);
  assert.equal(failed.framesDecodedDelta, 1);

  const passed = judgeInboundVideo(before, steady, THRESHOLDS);
  assert.equal(passed.ok, true);
  assert.deepEqual(passed.failures, []);
});

test('judgeInboundVideo pairs the one video report present on both sides by id, ignoring audio and unmatched video reports in any order', () => {
  const audio = { id: 'IT01A1111', type: 'inbound-rtp', kind: 'audio', packetsReceived: 10 };
  const target = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41 };
  const stale = { id: 'IT01V4444', type: 'inbound-rtp', kind: 'video', framesDecoded: 10 };
  const fresh = { id: 'IT01V5555', type: 'inbound-rtp', kind: 'video', framesDecoded: 500 };
  const before = [['IT01A1111', audio], ['IT01V3333', target], ['IT01V4444', stale]];
  const after = [
    ['IT01V5555', fresh],
    ['IT01A1111', { ...audio, packetsReceived: 20 }],
    ['IT01V3333', { ...target, framesDecoded: 42 }],
  ];

  const paired = judgeInboundVideo(before, after, THRESHOLDS);
  assert.equal(paired.ok, true);
  assert.equal(paired.framesDecodedDelta, 1);

  const replaced = judgeInboundVideo(
    [['IT01V3333', target]],
    [['IT01V5555', fresh]],
    THRESHOLDS,
  );
  assert.equal(replaced.ok, false);
  assert.equal(replaced.framesDecodedDelta, null);
});

test('judgeInboundVideo fails when freezeCount goes backwards from 8 to 7 even though framesDecoded grows 41 to 42', () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41, freezeCount: 8 };
  const before = [['IT01V3333', video]];
  const after = [['IT01V3333', { ...video, framesDecoded: 42, freezeCount: 7 }]];

  const verdict = judgeInboundVideo(before, after, THRESHOLDS);
  assert.equal(verdict.ok, false);
  assert.equal(verdict.framesDecodedDelta, 1);
  assert.equal(verdict.failures.length, 1);
  assert.notEqual(verdict.failures[0], 'freezeCount increased');
});

test('judgeInboundVideo skips the freezeCount check with a skip message when it is missing or present on one side only, and reports no skip when both sides have it', () => {
  const before = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41 };
  const after = { ...before, framesDecoded: 42 };
  const beforeWithFreezeCount = { ...before, freezeCount: 7 };
  const afterWithFreezeCount = { ...after, freezeCount: 7 };

  for (const [beforeVideo, afterVideo] of [
    [before, after],
    [beforeWithFreezeCount, after],
    [before, afterWithFreezeCount],
  ]) {
    const verdict = judgeInboundVideo(
      [['IT01V3333', beforeVideo]],
      [['IT01V3333', afterVideo]],
      THRESHOLDS,
    );
    assert.equal(verdict.ok, true);
    assert.equal(verdict.framesDecodedDelta, 1);
    assert.equal(verdict.freezeCountDelta, null);
    assert.equal(Array.isArray(verdict.skips), true);
    assert.equal(verdict.skips.length, 1);
    assert.equal(typeof verdict.skips[0], 'string');
    assert.equal(verdict.skips[0].includes('freezeCount'), true);
  }

  const verdict = judgeInboundVideo(
    [['IT01V3333', beforeWithFreezeCount]],
    [['IT01V3333', afterWithFreezeCount]],
    THRESHOLDS,
  );
  assert.deepEqual(verdict.skips, []);
});

test('runStatsWindow evidence diagnostics report window deltas and mean QP per frame, and null for missing qpSum or zero decoded frames', async () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video' };
  const captureEvidence = async (before, after) => {
    const samples = [[[video.id, { ...video, ...before }]], [[video.id, { ...video, ...after }]]];
    let evidence;
    await stats.runStatsWindow({
      sample: async () => samples.shift(),
      wait: async () => {},
      writeEvidence: (value) => {
        evidence = value;
      },
      thresholds: THRESHOLDS,
    });
    return evidence;
  };

  const decoding = await captureEvidence(
    { framesDecoded: 40, packetsLost: 1, qpSum: 100, freezeCount: 0 },
    { framesDecoded: 43, packetsLost: 3, qpSum: 160, freezeCount: 0 },
  );
  assert.equal(decoding.diagnostics.framesDecodedDelta, 3);
  assert.equal(decoding.diagnostics.packetsLostDelta, 2);
  assert.equal(decoding.diagnostics.qpSumDelta, 60);
  assert.equal(decoding.diagnostics.windowMeanQp, 20);
  assert.deepEqual(decoding.diagnostics.before, { framesDecoded: 40, freezeCount: 0, packetsLost: 1, qpSum: 100 });
  assert.deepEqual(decoding.diagnostics.after, { framesDecoded: 43, freezeCount: 0, packetsLost: 3, qpSum: 160 });

  const missingQp = await captureEvidence({ framesDecoded: 40 }, { framesDecoded: 43 });
  assert.equal(missingQp.diagnostics.framesDecodedDelta, 3);
  assert.equal(missingQp.diagnostics.packetsLostDelta, null);
  assert.equal(missingQp.diagnostics.qpSumDelta, null);
  assert.equal(missingQp.diagnostics.windowMeanQp, null);
  assert.deepEqual(missingQp.diagnostics.before, { framesDecoded: 40, freezeCount: null, packetsLost: null, qpSum: null });
  assert.deepEqual(missingQp.diagnostics.after, { framesDecoded: 43, freezeCount: null, packetsLost: null, qpSum: null });

  const frozen = await captureEvidence(
    { framesDecoded: 41, packetsLost: 5, qpSum: 100 },
    { framesDecoded: 41, packetsLost: 3, qpSum: 100 },
  );
  assert.equal(frozen.diagnostics.framesDecodedDelta, 0);
  assert.equal(frozen.diagnostics.packetsLostDelta, -2);
  assert.equal(frozen.diagnostics.qpSumDelta, 0);
  assert.equal(frozen.diagnostics.windowMeanQp, null);
});

test('judgeInboundVideo fails with framesDecodedDelta null when framesDecoded is a numeric string, undefined, NaN or null on either side', () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video' };

  for (const [before, after] of [
    ['41', '42'],
    [41, '42'],
    [41, undefined],
    [NaN, 42],
    [null, 42],
  ]) {
    const verdict = judgeInboundVideo(
      [[video.id, { ...video, framesDecoded: before }]],
      [[video.id, { ...video, framesDecoded: after }]],
      THRESHOLDS,
    );
    assert.equal(verdict.ok, false);
    assert.equal(verdict.framesDecodedDelta, null);
    assert.ok(verdict.failures.length >= 1);
  }

  const passed = judgeInboundVideo(
    [[video.id, { ...video, framesDecoded: 41 }]],
    [[video.id, { ...video, framesDecoded: 44 }]],
    THRESHOLDS,
  );
  assert.equal(passed.ok, true);
  assert.equal(passed.framesDecodedDelta, 3);
});

test('runStatsWindow rejects a missing, non-integer, negative or non-numeric stats threshold before sampling, and accepts the repo thresholds', async () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41 };

  for (const key of ['webrtcStatsWindowMs', 'minFramesDecodedDelta', 'maxFreezeCountDelta']) {
    for (const bad of [undefined, 2.5, -1, '5000', NaN, null]) {
      const calls = [];
      const thresholds = { ...THRESHOLDS, [key]: bad };
      await assert.rejects(
        stats.runStatsWindow({
          sample: async () => {
            calls.push('sample');
            return [[video.id, video]];
          },
          wait: async () => calls.push('wait'),
          writeEvidence: () => calls.push('write'),
          thresholds,
        }),
        new RegExp(key),
      );
      assert.deepEqual(calls, []);
    }
  }

  const verdict = await stats.runStatsWindow({
    sample: async () => [[video.id, video]],
    wait: async () => {},
    writeEvidence: () => {},
    thresholds: THRESHOLDS,
  });
  assert.equal(verdict.ok, false);
});

test('runStatsWindow forwards each verdict skip message to the injected log, and logs nothing when freezeCount is present on both sides', async () => {
  const before = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41 };
  const after = { ...before, framesDecoded: 42 };
  const beforeWithFreezeCount = { ...before, freezeCount: 7 };
  const afterWithFreezeCount = { ...after, freezeCount: 7 };

  const run = async (beforeVideo, afterVideo) => {
    const samples = [[[beforeVideo.id, beforeVideo]], [[afterVideo.id, afterVideo]]];
    const logged = [];
    const verdict = await stats.runStatsWindow({
      sample: async () => samples.shift(),
      wait: async () => {},
      writeEvidence: () => {},
      log: (message) => logged.push(message),
      thresholds: THRESHOLDS,
    });
    return { verdict, logged };
  };

  const missing = await run(before, after);
  assert.equal(missing.verdict.ok, true);
  assert.equal(missing.logged.length, 1);
  assert.ok(missing.logged[0].includes('freezeCount unavailable, check skipped'));

  const present = await run(beforeWithFreezeCount, afterWithFreezeCount);
  assert.deepEqual(present.logged, []);

  const afterOnly = await run(before, afterWithFreezeCount);
  assert.equal(afterOnly.logged.length, 1);
  assert.ok(afterOnly.logged[0].includes('freezeCount unavailable, check skipped'));
});

test('runStatsWindow writes partial evidence with the first sample and the error message, then rethrows, when the second sample rejects', async () => {
  const firstSample = [['IT01V3333', { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41 }]];
  const samples = [firstSample];
  let evidence = null;

  await assert.rejects(
    stats.runStatsWindow({
      sample: async () => {
        const sample = samples.shift();
        if (sample === undefined) throw new Error('peer closed');
        return sample;
      },
      wait: async () => {},
      writeEvidence: (value) => {
        evidence = value;
      },
      thresholds: THRESHOLDS,
    }),
    /peer closed/,
  );

  assert.notEqual(evidence, null);
  assert.deepEqual(evidence.before, firstSample);
  assert.equal(evidence.after, null);
  assert.equal(evidence.error, 'peer closed');
});

test('runStatsWindow rejects a zero minFramesDecodedDelta or webrtcStatsWindowMs before sampling, because a frozen 41 to 41 window would otherwise pass', async () => {
  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41, freezeCount: 0 };

  for (const key of ['minFramesDecodedDelta', 'webrtcStatsWindowMs']) {
    const calls = [];
    const thresholds = { ...THRESHOLDS, [key]: 0 };
    await assert.rejects(
      stats.runStatsWindow({
        sample: async () => {
          calls.push('sample');
          return [[video.id, video]];
        },
        wait: async () => calls.push('wait'),
        writeEvidence: () => calls.push('write'),
        thresholds,
      }),
      new RegExp(key),
    );
    assert.deepEqual(calls, []);
  }
});

test('visual_thresholds.json carries the getStats fields as integers within bounds and with the agreed values (owv#290)', async () => {
  for (const [key, minimum, expected] of [
    ['webrtcStatsWindowMs', 1, 5000],
    ['minFramesDecodedDelta', 1, 1],
    ['maxFreezeCountDelta', 0, 0],
  ]) {
    assert.ok(Object.hasOwn(THRESHOLDS, key), key);
    assert.ok(Number.isInteger(THRESHOLDS[key]), key);
    assert.ok(THRESHOLDS[key] >= minimum, key);
    assert.equal(THRESHOLDS[key], expected, key);

    const missing = { ...THRESHOLDS };
    delete missing[key];
    for (const thresholds of [
      missing,
      { ...THRESHOLDS, [key]: String(expected) },
      { ...THRESHOLDS, [key]: 1.5 },
      { ...THRESHOLDS, [key]: -1 },
    ]) {
      const calls = [];
      await assert.rejects(
        stats.runStatsWindow({
          sample: async () => {
            calls.push('sample');
            return [];
          },
          wait: async () => {},
          writeEvidence: () => {},
          thresholds,
        }),
        new RegExp(key),
      );
      assert.deepEqual(calls, []);
    }
  }

  const video = { id: 'IT01V3333', type: 'inbound-rtp', kind: 'video', framesDecoded: 41, freezeCount: 0 };
  const before = [[video.id, video]];
  for (const minFramesDecodedDelta of [1, 3]) {
    const thresholds = { ...THRESHOLDS, minFramesDecodedDelta };
    const after = [[video.id, { ...video, framesDecoded: 41 + minFramesDecodedDelta }]];
    const verdict = judgeInboundVideo(before, after, thresholds);
    assert.equal(verdict.ok, true);
    assert.equal(verdict.framesDecodedDelta, minFramesDecodedDelta);
  }
});
