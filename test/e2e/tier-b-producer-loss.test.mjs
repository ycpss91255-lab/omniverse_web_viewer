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

import { judgeProducerLoss, pollUntil, producerLossBudgetMs } from './tier-b-producer-loss.mjs';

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
