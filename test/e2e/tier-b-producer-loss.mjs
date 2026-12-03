// Tier B producer-loss judge (owv#198): pure decision about the status
// sequence the viewer shows after the producer disappears mid-stream.
//
// No DOM, no fs: the spec samples #stream-status and hands the ordered
// observations here. Texts mirror apps/stream-only/src/streamStatus.js
// (STOPPED_TEXT, TERMINATED_TEXT).

const STOPPED_TEXT = 'stream stopped -- reconnecting...';
const TERMINATED_TEXT = 'stream ended -- the source is gone. Reload once it is back.';

/**
 * Classifies one #stream-status sample.
 *
 * @param {string} text Status text ('' when hidden).
 * @param {boolean} hasError Whether the element carries the error class.
 * @return {string} streaming | reconnecting | terminal | other
 */
export function classify(text, hasError) {
  if (text === '') return 'streaming';
  if (text === STOPPED_TEXT && !hasError) return 'reconnecting';
  if (text === TERMINATED_TEXT && hasError) return 'terminal';
  return 'other';
}

/**
 * Maps one raw #stream-status sample to a judge observation. The app's hide()
 * only adds the `hidden` class and keeps the last textContent, so a hidden
 * element is the "streaming" state whatever text it still holds (owv#198).
 *
 * @param {{text: string, hidden: boolean, error: boolean}} sample
 * @param {number} t ms since the stop.
 * @return {{t: number, text: string, error: boolean}}
 */
export function toObservation({text, hidden, error}, t) {
  if (hidden) return {t, text: '', error: false};
  return {t, text, error};
}

/**
 * Loss-detection tolerance (owv#237): the app arms its escalation timer at the
 * loss verdict (poll x samples of frozen frames), and the stop itself takes up
 * to the docker stop grace, so the stop-anchored elapsed time can exceed the
 * app's own 120000 ms by this much.
 *
 * @param {{frameStallPollMs: number, frameStallSamples: number,
 *     stopGraceMs: number}} limits
 * @return {number} ms
 */
export function detectionToleranceMs({frameStallPollMs, frameStallSamples, stopGraceMs}) {
  return frameStallPollMs * frameStallSamples + stopGraceMs;
}

/**
 * Judges the ordered observations taken after the producer was stopped.
 *
 * @param {Array<{t: number, text: string, error: boolean}>} observations t is
 *     ms since the stop.
 * @param {{deadlineMs?: number, toleranceMs?: number}=} options toleranceMs is
 *     the loss-detection offset (owv#237): the app arms its escalation timer at
 *     the loss verdict, not at the stop.
 * @return {{ok: boolean, sequence: string[], elapsedMs: (number|null),
 *     toleranceMs: number, reason: string}}
 */
export function judgeProducerLoss(observations, {deadlineMs = 120_000, toleranceMs = 0} = {}) {
  const sequence = [];
  let elapsedMs = null;
  for (const {t, text, error} of observations) {
    const state = classify(text, error);
    if (state === 'streaming') continue;
    if (sequence[sequence.length - 1] !== state) sequence.push(state);
    if (state === 'terminal') {
      elapsedMs = t;
      break;
    }
  }
  const inOrder = sequence.length === 2 && sequence[0] === 'reconnecting' &&
      sequence[1] === 'terminal';
  const ok = inOrder && elapsedMs <= deadlineMs + toleranceMs;
  let reason = '';
  if (inOrder && !ok) {
    reason = `terminal state at ${elapsedMs} ms is past the ${deadlineMs} ms deadline` +
        (toleranceMs > 0 ? ` (+${toleranceMs} ms detection tolerance)` : '');
  } else if (sequence.length === 1 && sequence[0] === 'reconnecting') {
    reason = `terminal state never reached within the ${deadlineMs} ms deadline`;
  } else if (!inOrder) {
    reason = 'unexpected sequence';
  }
  return {ok, sequence, elapsedMs, toleranceMs, reason};
}

/**
 * Total time the spec's own test timeout must add for the producer-loss phase.
 *
 * @param {{deadlineMs: number, stopWaitMs: number, marginMs: number}} budget
 * @return {number} ms
 */
export function producerLossBudgetMs({deadlineMs, stopWaitMs, marginMs}) {
  return deadlineMs + stopWaitMs + marginMs;
}

/**
 * Polls `check` until it returns truthy; rejects once `timeoutMs` has passed,
 * so a stop that never comes fails loud instead of hanging.
 *
 * @param {function(): (boolean|Promise<boolean>)} check
 * @param {{timeoutMs: number, intervalMs: number, now?: function(): number,
 *     sleep?: function(number): Promise<void>}} options
 * @return {Promise<void>}
 */
export async function pollUntil(check, {
  timeoutMs,
  intervalMs,
  now = Date.now,
  sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
}) {
  const start = now();
  for (;;) {
    if (await check()) return;
    if (now() - start >= timeoutMs) {
      throw new Error(`timed out after ${timeoutMs} ms`);
    }
    await sleep(intervalMs);
  }
}
