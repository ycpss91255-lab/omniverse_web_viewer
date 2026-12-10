// Unit tests for the Tier B session warm-up (tier-b-warmup.mjs), #126.
//
// Run by `node --test` in the devel-test image (tier_b_warmup.bats). The frame
// readings below are not invented: they are copied from the log of the run in
// which #126 was observed (run 46061434067, attempt 1, job
// `tier-b-visual-e2e`) and from the passing rerun (attempt 2). The thresholds
// are loaded from the same script/ci/visual_thresholds.json the spec, the driver
// and the attestation verifier read. The expected boundary fixtures are literals
// written in the test.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { classifyReading, isPicture, warmUpSession } from './tier-b-warmup.mjs';
import * as warmup from './tier-b-warmup.mjs';

const THRESHOLDS = JSON.parse(
  readFileSync(new URL('../../script/ci/visual_thresholds.json', import.meta.url), 'utf8'),
);

// Run 46061434067 attempt 1: the warm-up logged "session attempt 1/4: frames
// advancing", then every sample for the next 35 s was exactly this.
const OBSERVED_ADVANCING_BLACK = Object.freeze({
  width: 1920,
  height: 1080,
  meanLuma: 0.015339142058573337,
  maxLuma: 81.7192,
  brightFraction: 0.00024304289707133308,
  sampled: 8229,
});
// Same run, after `SERVER_DISCONNECTED` and the producer's `NVST_R_BUSY`:
// every sample until the 120 s poll gave up.
const OBSERVED_GONE = Object.freeze({
  width: 0,
  height: 0,
  meanLuma: 0,
  maxLuma: 0,
  brightFraction: 0,
  sampled: 0,
});
// Attempt 2 (the rerun that passed), its first sample.
const OBSERVED_PICTURE = Object.freeze({
  width: 1920,
  height: 1080,
  meanLuma: 151.9141954551002,
  maxLuma: 189.2166,
  brightFraction: 0.9998784785514643,
  sampled: 8229,
});

const SAMPLE_MS = 1_000;
const WINDOW_MS = 30_000;

/**
 * A scripted producer: `sessions[n]` is the list of readings session n+1
 * gives, one per sampling interval; a session that runs out keeps repeating
 * its last reading. The clock advances one interval per reading.
 */
function scriptedProducer(sessions) {
  let clock = 0;
  let current = -1;
  let index = 0;
  const opened = [];
  const lines = [];
  return {
    opened,
    lines,
    now: () => clock,
    log: (line) => lines.push(line),
    openSession: async (attempt) => {
      opened.push(attempt);
      current = attempt - 1;
      index = 0;
    },
    observe: async () => {
      clock += SAMPLE_MS;
      const readings = sessions[Math.min(current, sessions.length - 1)];
      const reading = readings[Math.min(index, readings.length - 1)];
      index += 1;
      return reading;
    },
  };
}

/** `count` readings with the counter moving by `step` from `start`. */
function readings(stats, count, start, step) {
  return Array.from({ length: count }, (_, i) => ({ frames: start + i * step, stats }));
}

function runWarmUp(producer, maxAttempts) {
  return warmUpSession({
    maxAttempts,
    attemptWindowMs: WINDOW_MS,
    thresholds: THRESHOLDS,
    openSession: producer.openSession,
    observe: producer.observe,
    now: producer.now,
    log: producer.log,
  });
}

test('#126: a session with advancing BLACK frames is not accepted; the next session is', async () => {
  // The run as it happened: frames advance but are black, then the session
  // dies (0x0, counter frozen). Accepting session 1 is what sent the spec into
  // 120 s of sampling a dead session instead of opening a new one.
  const failedSession = [
    ...readings(OBSERVED_ADVANCING_BLACK, 35, 60, 60),
    ...readings(OBSERVED_GONE, 1, 0, 0),
  ];
  const producer = scriptedProducer([failedSession, readings(OBSERVED_PICTURE, 5, 60, 60)]);

  const result = await runWarmUp(producer, 6);

  assert.deepEqual(producer.opened, [1, 2]);
  assert.ok(result, 'the second session carried a picture and must be accepted');
  assert.equal(result.attempt, 2);
  assert.deepEqual(result.stats, OBSERVED_PICTURE);
  assert.match(producer.lines[0], /attempt 1\/6: frames advancing but every sample black/);
});

test('a session with a picture is accepted on its first advancing reading', async () => {
  // Two shapes a good session arrives in: already decoding at the first
  // reading, or starting from zero decoded frames and then moving.
  for (const session of [
    readings(OBSERVED_PICTURE, 5, 120, 60),
    [...readings(OBSERVED_GONE, 2, 0, 0), ...readings(OBSERVED_PICTURE, 5, 30, 60)],
  ]) {
    const producer = scriptedProducer([session]);
    const result = await runWarmUp(producer, 6);
    assert.deepEqual(producer.opened, [1]);
    assert.ok(result);
    assert.equal(result.attempt, 1);
    assert.deepEqual(result.stats, OBSERVED_PICTURE);
  }
});

test('a frozen picture is never accepted: the frame counter must move', async () => {
  const producer = scriptedProducer([readings(OBSERVED_PICTURE, 5, 1, 0)]);

  const result = await runWarmUp(producer, 3);

  assert.equal(result, null);
  assert.deepEqual(producer.opened, [1, 2, 3]);
  assert.match(producer.lines[2], /no advancing frames/);
});

test('a producer that is black on every session fails closed after the last attempt', async () => {
  const producer = scriptedProducer([readings(OBSERVED_ADVANCING_BLACK, 40, 60, 60)]);

  const result = await runWarmUp(producer, 6);

  assert.equal(result, null);
  assert.deepEqual(producer.opened, [1, 2, 3, 4, 5, 6]);
  assert.equal(producer.lines.length, 6);
});

test('each session gets the whole window and no more', async () => {
  const producer = scriptedProducer([readings(OBSERVED_GONE, 1, 0, 0)]);

  await runWarmUp(producer, 2);

  // One reading per interval, the window is 30 intervals, two sessions.
  assert.equal(producer.now(), 2 * (WINDOW_MS / SAMPLE_MS) * SAMPLE_MS);
});

test('isPicture: the observed picture passes and the observed black frames fail', () => {
  assert.equal(isPicture(OBSERVED_PICTURE, THRESHOLDS), true);
  assert.equal(isPicture(OBSERVED_ADVANCING_BLACK, THRESHOLDS), false);
  assert.equal(isPicture(OBSERVED_GONE, THRESHOLDS), false);
});

test('isPicture: the thresholds are inclusive and both luma bounds are required', () => {
  const atBounds = {
    ...OBSERVED_PICTURE,
    meanLuma: THRESHOLDS.minMeanLuma,
    maxLuma: THRESHOLDS.minMaxLuma,
  };
  assert.equal(isPicture(atBounds, THRESHOLDS), true);
  assert.equal(isPicture({ ...atBounds, meanLuma: THRESHOLDS.minMeanLuma - 0.001 }, THRESHOLDS), false);
  assert.equal(isPicture({ ...atBounds, maxLuma: THRESHOLDS.minMaxLuma - 0.001 }, THRESHOLDS), false);
});

test('classifyReading: a session\'s first reading is never advancing', () => {
  const reading = { frames: 500, stats: OBSERVED_PICTURE };
  assert.equal(classifyReading(null, reading, THRESHOLDS), 'not-advancing');
  assert.equal(classifyReading(0, reading, THRESHOLDS), 'not-advancing');
  assert.equal(classifyReading(500, reading, THRESHOLDS), 'not-advancing');
  assert.equal(classifyReading(440, reading, THRESHOLDS), 'usable');
});

test('classifyReading: advancing black frames are told apart from a usable session', () => {
  const black = { frames: 500, stats: OBSERVED_ADVANCING_BLACK };
  assert.equal(classifyReading(440, black, THRESHOLDS), 'advancing-black');
});

test('owv#143: luma passes but the known-colour patch is absent => not a verified picture', () => {
  // The isaac default-grey-grid case (isaac#173): a lit, bright frame of the
  // wrong scene. OBSERVED_PICTURE passes every luma threshold (mean 151.9 >= 8,
  // max 189.2 >= 32, bright 0.9998 >= 0.1) and has no patch-coloured pixel.
  const frame = { ...OBSERVED_PICTURE, patchFraction: 0 };

  assert.equal(isPicture(frame, THRESHOLDS), true, 'luma alone accepts this frame');
  assert.equal(warmup.isVerifiedPicture(frame, THRESHOLDS), false);
});

test('owv#143: reduceFrame counts patch-coloured pixels within tolerance, at the given stride', () => {
  // 100 RGBA pixels, worked by hand (patchColor 255,0,255; tolerance 64 per
  // channel, both read from visual_thresholds.json):
  //   idx 0,2,4,6,8   exactly (255,0,255)        in
  //   idx 10,12,14    (230,20,225): diffs 25,20,30   in, inside tolerance
  //   idx 16,18       (190,0,255): R diff 65     out, just past tolerance
  //   idx 1,3         exactly (255,0,255)        in, but odd indices
  //   all others      grey 128
  const rgba = new Uint8ClampedArray(100 * 4);
  const put = (i, r, g, b) => rgba.set([r, g, b, 255], i * 4);
  for (let i = 0; i < 100; i += 1) {
    put(i, 128, 128, 128);
  }
  for (const i of [0, 2, 4, 6, 8, 1, 3]) {
    put(i, 255, 0, 255);
  }
  for (const i of [10, 12, 14]) {
    put(i, 230, 20, 225);
  }
  for (const i of [16, 18]) {
    put(i, 190, 0, 255);
  }

  // Stride 1 looks at all 100 pixels: 5 + 2 exact + 3 tolerated = 10.
  const every = warmup.reduceFrame(rgba, THRESHOLDS, 40, 1);
  assert.equal(every.sampled, 100);
  assert.equal(every.patchFraction, 0.1);

  // Stride 2 looks at the 50 even pixels: 5 exact + 3 tolerated = 8.
  const evens = warmup.reduceFrame(rgba, THRESHOLDS, 40, 2);
  assert.equal(evens.sampled, 50);
  assert.equal(evens.patchFraction, 0.16);

  // The producer's checkerboard tiles are grey (62 and 15): no patch pixel.
  const board = new Uint8ClampedArray(100 * 4);
  for (let i = 0; i < 100; i += 1) {
    const v = i % 2 === 0 ? 62 : 15;
    board.set([v, v, v, 255], i * 4);
  }
  assert.equal(warmup.reduceFrame(board, THRESHOLDS, 40, 1).patchFraction, 0);
});

test('owv#267: reduceFrame counts pixels at channel diff 64', () => {
  // owv#267: These fixtures assume patchColor [255, 0, 255] and
  // patchTolerance 64 from script/ci/visual_thresholds.json. The <= boundary
  // includes pixels with a channel difference of 64.
  assert.deepEqual(THRESHOLDS.patchColor, [255, 0, 255]);
  assert.equal(THRESHOLDS.patchTolerance, 64);

  const cases = [
    { channel: 'R', diff: 64, pixel: [191, 0, 255, 255] },
    { channel: 'R', diff: 63, pixel: [192, 0, 255, 255] },
    { channel: 'G', diff: 64, pixel: [255, 64, 255, 255] },
    { channel: 'G', diff: 63, pixel: [255, 63, 255, 255] },
    { channel: 'B', diff: 64, pixel: [255, 0, 191, 255] },
    { channel: 'B', diff: 63, pixel: [255, 0, 192, 255] },
  ];
  for (const { channel, diff, pixel } of cases) {
    const rgba = new Uint8ClampedArray(pixel);
    const { sampled, patchFraction } = warmup.reduceFrame(rgba, THRESHOLDS, 40, 1);
    assert.equal(sampled, 1, `${channel} diff ${diff} samples one pixel`);
    assert.equal(patchFraction, 1, `${channel} diff ${diff} counts as patch`);
  }
});

test('owv#267: reduceFrame counts only diff 64 in adjacent 64/65 pairs', () => {
  // owv#267: These fixtures assume patchColor [255, 0, 255] and
  // patchTolerance 64 from script/ci/visual_thresholds.json.
  assert.deepEqual(THRESHOLDS.patchColor, [255, 0, 255]);
  assert.equal(THRESHOLDS.patchTolerance, 64);

  const cases = [
    { channel: 'R', buf: [191, 0, 255, 255, 190, 0, 255, 255] },
    { channel: 'G', buf: [255, 64, 255, 255, 255, 65, 255, 255] },
    { channel: 'B', buf: [255, 0, 191, 255, 255, 0, 190, 255] },
  ];
  for (const { channel, buf } of cases) {
    const { sampled, patchFraction } = warmup.reduceFrame(new Uint8ClampedArray(buf), THRESHOLDS, 40, 1);
    assert.equal(sampled, 2, `${channel} diff 64/65 pair samples two pixels`);
    assert.equal(patchFraction, 0.5, `${channel} diff 64/65 pair counts only diff 64 as patch`);
  }
});

test('owv#264: reduceFrame rebuilt from toString() (as the spec injects it) matches the direct call', () => {
  // owv#264 mirrors source assembly in tier-b-visual.spec.ts:282 and
  // reconstruction at tier-b-visual.spec.ts:271. This only catches free
  // variables missing from new Function scope (module constants, imports,
  // closures). Node globals such as process exist in Node but not in the
  // browser. Browser-only globals, canvas readback, and spec-only changes
  // to how the source is passed are out of scope.
  // The fixture counts assume patchColor [255,0,255] and patchTolerance 64
  // from script/ci/visual_thresholds.json; update the hand-counted
  // expectations if those change.
  const reduceSource = `${warmup.isPatchPixel.toString()}\n${warmup.reduceFrame.toString()}`;
  const rebuilt = new Function(`${reduceSource}\nreturn reduceFrame;`)();
  assert.notStrictEqual(rebuilt, warmup.reduceFrame);

  const rgba = new Uint8ClampedArray(100 * 4);
  const put = (i, r, g, b) => rgba.set([r, g, b, 255], i * 4);
  for (let i = 0; i < 100; i += 1) {
    put(i, 128, 128, 128);
  }
  for (const i of [0, 2, 4, 6, 8, 1, 3]) {
    put(i, 255, 0, 255);
  }
  for (const i of [10, 12, 14]) {
    put(i, 230, 20, 225);
  }
  for (const i of [16, 18]) {
    put(i, 190, 0, 255);
  }

  const every = rebuilt(rgba, THRESHOLDS, 40, 1);
  assert.deepStrictEqual(every, warmup.reduceFrame(rgba, THRESHOLDS, 40, 1));
  assert.strictEqual(every.sampled, 100);
  assert.strictEqual(every.patchFraction, 0.1);

  const evens = rebuilt(rgba, THRESHOLDS, 40, 2);
  assert.deepStrictEqual(evens, warmup.reduceFrame(rgba, THRESHOLDS, 40, 2));
  assert.strictEqual(evens.sampled, 50);
  assert.strictEqual(evens.patchFraction, 0.16);

  assert.throws(() => {
    const withoutHelper = new Function(`${warmup.reduceFrame.toString()}\nreturn reduceFrame;`)();
    withoutHelper(rgba, THRESHOLDS, 40, 1);
  }, { name: 'ReferenceError', message: /isPatchPixel is not defined/ });
});

test('owv#143: the patch threshold is inclusive, through hasPatch and isVerifiedPicture', () => {
  // The threshold is read from visual_thresholds.json.
  // Accepting both pairs (0.01/0.0099 and 0.016/0.0159) is temporary.
  // Any other threshold fails. The owv#266 PR changes minPatchFraction
  // from 0.01 to 0.016 and narrows the accepted pairs to 0.016/0.0159 alone.
  // The owv#279 PR must merge first.
  const EXPECTED = new Map([
    [0.01, { at: 0.01, below: 0.0099 }],
    [0.016, { at: 0.016, below: 0.0159 }],
  ]);
  const pair = EXPECTED.get(THRESHOLDS.minPatchFraction);
  assert.ok(pair, `unsupported minPatchFraction ${THRESHOLDS.minPatchFraction}: expected one of 0.01, 0.016`);
  const lit = { ...OBSERVED_PICTURE };

  const atBound = { ...lit, patchFraction: pair.at };
  assert.equal(warmup.hasPatch(atBound, THRESHOLDS), true);
  assert.equal(warmup.isVerifiedPicture(atBound, THRESHOLDS), true);

  const justBelow = { ...lit, patchFraction: pair.below };
  assert.equal(warmup.hasPatch(justBelow, THRESHOLDS), false);
  assert.equal(warmup.isVerifiedPicture(justBelow, THRESHOLDS), false);

  const above = { ...lit, patchFraction: 0.05 };
  assert.equal(warmup.hasPatch(above, THRESHOLDS), true);
  assert.equal(warmup.isVerifiedPicture(above, THRESHOLDS), true);
});

test('owv#143: a patch alone does not make a verified picture, luma is still required', () => {
  const darkWithPatch = { ...OBSERVED_GONE, patchFraction: 0.5 };
  assert.equal(warmup.hasPatch(darkWithPatch, THRESHOLDS), true);
  assert.equal(warmup.isVerifiedPicture(darkWithPatch, THRESHOLDS), false);
});

test('owv#143: the warm-up stays luma-only, a patchless picture is a usable session', () => {
  // Session health is not scene identity: reloading cannot fix a wrong scene,
  // so the verdict on the scene is made by isVerifiedPicture at the final
  // assertion (see the test above), not by the warm-up.
  const reading = { frames: 500, stats: { ...OBSERVED_PICTURE, patchFraction: 0 } };
  assert.equal(classifyReading(440, reading, THRESHOLDS), 'usable');
});
