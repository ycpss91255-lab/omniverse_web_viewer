// Unit tests for the Tier B producer-loss judge (tier-b-producer-loss.mjs),
// owv#198.
//
// Run by `node --test` in the devel-test image (tier_b_producer_loss.bats).
// The status texts below are copied from apps/stream-only/src/streamStatus.js
// (STOPPED_TEXT :183, TERMINATED_TEXT :187), not derived from the module under
// test. 41800 ms is a hand-written literal inside the 37-71 s window measured
// for the library giving up after the producer is gone.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { classify, detectionToleranceMs, judgeProducerLoss, pollUntil, producerLossBudgetMs, toObservation } from './tier-b-producer-loss.mjs';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { FRAME_STALL_POLL_MS, FRAME_STALL_SAMPLES, TERMINAL_ESCALATION_MS } from '../../apps/stream-only/src/streamStatus.js';

const STREAMING_TEXT = '';
const STOPPED_TEXT = 'stream stopped -- reconnecting...';
const TERMINATED_TEXT = 'stream ended -- the source is gone. Reload once it is back.';

test('judgeProducerLoss: streaming, then reconnecting, then terminal inside the deadline is ok', () => {
  const verdict = judgeProducerLoss([
    { t: 0, text: STREAMING_TEXT, error: false },
    { t: 250, text: STREAMING_TEXT, error: false },
    { t: 1200, text: STOPPED_TEXT, error: false },
    { t: 20000, text: STOPPED_TEXT, error: false },
    { t: 41800, text: TERMINATED_TEXT, error: true },
  ]);

  assert.equal(verdict.ok, true);
  assert.deepEqual(verdict.sequence, ['reconnecting', 'terminal']);
  assert.equal(verdict.elapsedMs, 41800);
});

test('producerLossBudgetMs: adds the stop wait and the margin on top of the deadline', () => {
  // Hand-written: 120000 + 60000 + 30000 = 210000 (3.5 minutes).
  assert.equal(
      producerLossBudgetMs({ deadlineMs: 120000, stopWaitMs: 60000, marginMs: 30000 }),
      210000);
});

test('pollUntil: a check that never turns true rejects with timed out instead of waiting forever', async () => {
  // Fake clock: time only moves when the poller sleeps, so the test is
  // instant and does not depend on the real clock.
  let nowMs = 0;
  let calls = 0;

  await assert.rejects(
      pollUntil(() => { calls += 1; return false; }, {
        timeoutMs: 1000,
        intervalMs: 250,
        now: () => nowMs,
        sleep: async (ms) => { nowMs += ms; },
      }),
      /timed out after 1000 ms/);

  // Hand-written: checks at t=0,250,500,750,1000 -> 5 calls, then give up.
  assert.equal(calls, 5);
});

test('judgeProducerLoss: a terminal state one ms past the deadline is not ok and the reason names the deadline', () => {
  const verdict = judgeProducerLoss([
    { t: 1200, text: STOPPED_TEXT, error: false },
    { t: 120001, text: TERMINATED_TEXT, error: true },
  ]);

  assert.equal(verdict.ok, false);
  assert.deepEqual(verdict.sequence, ['reconnecting', 'terminal']);
  // Hand-written: the failure message must say why (late), with the 120000 ms
  // limit, not a generic "unexpected sequence".
  assert.match(verdict.reason, /120000/);
});

test('judgeProducerLoss: reconnecting that never reaches terminal is not ok and the reason names the deadline', () => {
  const verdict = judgeProducerLoss([
    { t: 1200, text: STOPPED_TEXT, error: false },
    { t: 60000, text: STOPPED_TEXT, error: false },
    { t: 120000, text: STOPPED_TEXT, error: false },
  ]);

  assert.equal(verdict.ok, false);
  assert.deepEqual(verdict.sequence, ['reconnecting']);
  assert.equal(verdict.elapsedMs, null);
  // Hand-written: a terminal state that never came must say so with the
  // 120000 ms limit, not the generic "unexpected sequence".
  assert.match(verdict.reason, /never.*120000|120000.*never/);
});

// owv#198 review round 1: the judge must be bound to the app's real status
// texts and escalation limit, not to copies that can drift apart. The app
// constants are read from the copied source (STOPPED_TEXT / TERMINATED_TEXT
// are not exported; TERMINAL_ESCALATION_MS is imported), and the judge is then
// driven with them, so the check is behavioural: a judge whose own texts or
// default deadline differ classifies the real ones wrongly.
const STATUS_SRC = readFileSync(
    fileURLToPath(new URL('../../apps/stream-only/src/streamStatus.js', import.meta.url)),
    'utf8');

/** Reads the string literal assigned to `const <name> = '...';` in the app source. */
function appText(name) {
  const m = STATUS_SRC.match(new RegExp(`^const ${name} = '([^']*)';`, 'm'));
  assert.ok(m, `${name} not found in streamStatus.js`);
  return m[1];
}

test('classify: the app\'s real STOPPED_TEXT is reconnecting and its real TERMINATED_TEXT is terminal', () => {
  assert.equal(classify(appText('STOPPED_TEXT'), false), 'reconnecting');
  assert.equal(classify(appText('TERMINATED_TEXT'), true), 'terminal');
});

test('judgeProducerLoss: the default deadline is the app\'s TERMINAL_ESCALATION_MS (accepted at it, rejected one ms past it)', () => {
  const stopped = { t: 1200, text: appText('STOPPED_TEXT'), error: false };
  const terminalAt = (t) => ({ t, text: appText('TERMINATED_TEXT'), error: true });

  assert.equal(judgeProducerLoss([stopped, terminalAt(TERMINAL_ESCALATION_MS)]).ok, true);
  assert.equal(judgeProducerLoss([stopped, terminalAt(TERMINAL_ESCALATION_MS + 1)]).ok, false);
});

test('toObservation: a hidden #stream-status that still holds stale text reads as streaming (owv#198 review round 2)', () => {
  // streamStatus.js hide() only adds the `hidden` class; the last textContent
  // ('Connecting...' from index.html) stays in the DOM on a healthy stream.
  const hiddenStale = toObservation({ text: 'Connecting...', hidden: true, error: false }, 250);
  assert.deepEqual(hiddenStale, { t: 250, text: '', error: false });

  // The judge accepts the real healthy-then-lost sequence built that way.
  const verdict = judgeProducerLoss([
    toObservation({ text: 'Connecting...', hidden: true, error: false }, 0),
    toObservation({ text: appText('STOPPED_TEXT'), hidden: false, error: false }, 1200),
    toObservation({ text: appText('TERMINATED_TEXT'), hidden: false, error: true }, 41800),
  ]);
  assert.equal(verdict.ok, true);
  assert.deepEqual(verdict.sequence, ['reconnecting', 'terminal']);
});

test('toObservation: a visible status keeps its text and error flag', () => {
  assert.deepEqual(
      toObservation({ text: appText('TERMINATED_TEXT'), hidden: false, error: true }, 99),
      { t: 99, text: appText('TERMINATED_TEXT'), error: true });
});

test('judgeProducerLoss: a detection tolerance extends the deadline by exactly that much (owv#237)', () => {
  // Hand-written worked literal: the app arms its 120000 ms escalation at the
  // loss verdict, 5 samples x 1000 ms after the stop, plus a 2000 ms stop
  // grace -> 120000 + 5000 + 2000 = 127000 ms is the latest legal terminal.
  const atLimit = judgeProducerLoss([
    { t: 1200, text: STOPPED_TEXT, error: false },
    { t: 127000, text: TERMINATED_TEXT, error: true },
  ], { toleranceMs: 7000 });
  assert.equal(atLimit.ok, true);
  assert.equal(atLimit.toleranceMs, 7000);

  const pastLimit = judgeProducerLoss([
    { t: 1200, text: STOPPED_TEXT, error: false },
    { t: 127001, text: TERMINATED_TEXT, error: true },
  ], { toleranceMs: 7000 });
  assert.equal(pastLimit.ok, false);
  assert.match(pastLimit.reason, /120000/);
  assert.match(pastLimit.reason, /7000/);
});

test('detectionToleranceMs: poll x samples + stop grace, from the given limits (owv#237)', () => {
  // Hand-written worked literals: 1000*5+2000 and 500*4+1000.
  assert.equal(detectionToleranceMs({ frameStallPollMs: 1000, frameStallSamples: 5, stopGraceMs: 2000 }), 7000);
  assert.equal(detectionToleranceMs({ frameStallPollMs: 500, frameStallSamples: 4, stopGraceMs: 1000 }), 3000);
});

test('producer-loss-limits.json: poll and samples equal the app\'s FRAME_STALL_* exports, grace is 2000 ms (owv#237)', () => {
  // The limits file is the one source the spec and the driver read the
  // detection tolerance from. If the app's loss-verdict timing changes, this
  // fails instead of silently skewing Tier B. stopGraceMs is a hand-written
  // literal: the driver stops the producer with `docker stop --time 2`.
  const limits = JSON.parse(readFileSync(
      fileURLToPath(new URL('../../script/ci/producer-loss-limits.json', import.meta.url)),
      'utf8'));
  assert.equal(limits.frameStallPollMs, FRAME_STALL_POLL_MS);
  assert.equal(limits.frameStallSamples, FRAME_STALL_SAMPLES);
  assert.equal(limits.stopGraceMs, 2000);
});
