// Tier-1 browser status-state e2e, driven by an in-page WebRTC loopback (#62).
//
// Goal: stop needing a human in front of a browser to know the #stream-status
// states are right. Two of the four fixes in the #53 / #56 / #58 / #60 run were
// caught ONLY by someone watching the page, because nothing in CI could reach
// the states: the unit specs drive fake elements (a `classList` backed by a
// Set, a video stub with emit()), which can prove the controller's logic but
// never that the real stylesheet hides anything or that the error colour
// applies; and config-dial.spec.ts runs a real browser but against a DEAD host,
// so no frame ever renders and no loss state is ever entered.
//
// The missing ingredient is real media, and it does not need a producer. A
// canvas `captureStream()` piped through a local RTCPeerConnection pair into
// the page's own #remote-video produces REAL `loadeddata` / `playing` events on
// the REAL element, with real decoded frames behind them -- no GPU, no Isaac,
// no Kit, no server. (WebRTC samples: content/capture/canvas-pc.)
//
// What that buys, in a real browser:
//   - frames arrive  -> the readout is genuinely invisible (real CSS)
//   - frames stall   -> the recoverable state, in its real colour and wording
//   - stall persists -> the terminal state, distinguishable and latched
//
// The last two only became reachable with #62's frame-progress watchdog: the
// loss states used to be entered solely from the library's `onStop`, which a
// test cannot make the library call. Driving them from observable media is what
// makes the whole state machine testable here.
//
// STILL NOT COVERED (deliberately): that a real Kit produces a real, non-black
// picture. That needs a real producer and stays with Tier B (#48, isaac#223,
// isaac#173). The loopback proves the viewer's reaction to media, not the media.
import { test, expect, type Page } from '@playwright/test';

const BASE_URL = process.env.OWV_BASE_URL || 'http://127.0.0.1:5174';
const MODE = process.env.OWV_MODE || 'stream-only';

// The two colours index.html actually declares for #stream-status: the base
// grey and the `.error` red. Asserting the computed values is the point -- a
// class-membership check (all the unit specs can do) would have passed just as
// happily if the stylesheet had never shipped.
const BASE_COLOR = 'rgb(139, 148, 158)'; // #8b949e
const ERROR_COLOR = 'rgb(248, 81, 73)'; // #f85149

// Wall-clock budget for the states the app derives. Kept as generous single
// values rather than mirrored constants -- this spec asserts the OBSERVED
// behaviour, not the app's numbers.
//
// ~5 s of stalled frames announces the recoverable state.
const RECOVERABLE_TIMEOUT_MS = 15_000;
// The two verdicts -- "the source is gone" and "it never started" -- wait for
// the streaming library to stop trying (#101). They used to come from the
// app's own 15 s / 20 s windows, and measured against ov-web-rtc 6.8.2 the
// library was still dialing for a minute after those fired. Against this dead
// test host, a black-holed address, the library gives up ~71 s after its first
// attempt: six attempts (maxReconnects 5), each ~10 s of its internal sign-in
// timeout plus the 2 s reconnect delay.
const TERMINAL_TIMEOUT_MS = 100_000;
const NEVER_STARTED_TIMEOUT_MS = 100_000;
// How long the library must stay silent after a verdict before "it had stopped"
// is believed. One attempt interval against this host is ~12 s, so 15 s of no
// new socket means it was not merely between two attempts.
const QUIET_AFTER_VERDICT_MS = 15_000;
// When the late producer of the #73 / #101 spec starts: past the 20 s at which
// the old connect window used to declare, and well inside the library's ~71 s.
const LATE_PRODUCER_MS = 25_000;

interface Loopback {
  sender: RTCRtpSender;
  track: MediaStreamTrack;
  timer: number;
}

declare global {
  interface Window {
    __OWV_LOOPBACK__?: Loopback;
    __OWV_WS_OPENED__?: number[];
  }
}

/**
 * Build the in-page loopback and point #remote-video at its receiving end.
 * Non-trickle ICE (offer/answer exchanged only once gathering has completed),
 * so there is no candidate-before-remote-description race to flake on.
 *
 * `holdAgainstTeardown` makes the element KEEP the media (#75). The streaming
 * library nulls `#remote-video.srcObject` at the start of every session-start
 * attempt -- observed, not assumed: with the loopback running against the dead
 * test host, `srcObject` went null and the decoded-frame counter reset to 0
 * within 200 ms of each `onStart`. A producer whose frames keep arriving is
 * precisely the case #75 is about, so the option ignores those null
 * assignments and lets the picture play on. Default off, so every spec written
 * before #75 drives a byte-identical loopback.
 */
async function startLoopback(page: Page, holdAgainstTeardown = false): Promise<void> {
  await page.evaluate(async (holdMedia: boolean) => {
    // Replacing an earlier loopback (the latch check builds a second one).
    if (window.__OWV_LOOPBACK__) {
      window.clearInterval(window.__OWV_LOOPBACK__.timer);
    }
    const canvas = document.createElement('canvas');
    canvas.width = 320;
    canvas.height = 240;
    const ctx = canvas.getContext('2d') as CanvasRenderingContext2D;
    let tick = 0;
    // Every repaint is a new captured frame; the hue keeps changing so the
    // encoder always has something to send.
    const paint = (): void => {
      tick += 1;
      ctx.fillStyle = `hsl(${(tick * 13) % 360}, 90%, 45%)`;
      ctx.fillRect(0, 0, canvas.width, canvas.height);
    };
    paint();
    const timer = window.setInterval(paint, 33);

    const stream = canvas.captureStream(30);
    const track = stream.getVideoTracks()[0];
    const pc1 = new RTCPeerConnection();
    const pc2 = new RTCPeerConnection();
    const gathered = (pc: RTCPeerConnection): Promise<void> =>
      new Promise((resolve) => {
        if (pc.iceGatheringState === 'complete') {
          resolve();
          return;
        }
        pc.addEventListener('icegatheringstatechange', () => {
          if (pc.iceGatheringState === 'complete') {
            resolve();
          }
        });
      });
    const inbound = new Promise<MediaStreamTrack>((resolve) => {
      pc2.addEventListener('track', (e) => resolve(e.track));
    });

    const sender = pc1.addTrack(track, stream);
    await pc1.setLocalDescription(await pc1.createOffer());
    await gathered(pc1);
    await pc2.setRemoteDescription(pc1.localDescription as RTCSessionDescription);
    await pc2.setLocalDescription(await pc2.createAnswer());
    await gathered(pc2);
    await pc1.setRemoteDescription(pc2.localDescription as RTCSessionDescription);

    const video = document.getElementById('remote-video') as HTMLVideoElement;
    if (holdMedia) {
      const proto = Object.getOwnPropertyDescriptor(
        HTMLMediaElement.prototype,
        'srcObject',
      ) as PropertyDescriptor;
      Object.defineProperty(video, 'srcObject', {
        configurable: true,
        get(this: HTMLVideoElement) {
          return (proto.get as () => MediaStream | null).call(this);
        },
        set(this: HTMLVideoElement, value: MediaStream | null) {
          // Only a teardown is ignored; handing the element real media still
          // works, so nothing about the app's own path is faked here.
          if (value) {
            (proto.set as (v: MediaStream | null) => void).call(this, value);
          }
        },
      });
    }
    video.srcObject = new MediaStream([await inbound]);
    try {
      await video.play();
    } catch {
      /* the element is already autoplay + video-only; a rejection is harmless */
    }
    window.__OWV_LOOPBACK__ = { sender, track, timer };
  }, holdAgainstTeardown);
}

/** Decoded frames delivered to #remote-video so far. */
function framesRendered(page: Page): Promise<number> {
  return page.evaluate(() => {
    const video = document.getElementById('remote-video') as HTMLVideoElement;
    return typeof video.getVideoPlaybackQuality === 'function'
      ? video.getVideoPlaybackQuality().totalVideoFrames
      : 0;
  });
}

/** Wait until the loopback is actually delivering frames to the element. */
async function expectFramesFlowing(page: Page): Promise<void> {
  await expect
    .poll(() => framesRendered(page), {
      message: 'the WebRTC loopback never delivered a frame to #remote-video',
      timeout: 20_000,
    })
    .toBeGreaterThan(0);
}

/**
 * Cut the media off at the sender without tearing anything down: the canvas
 * keeps painting and the peer connection stays up, but no frame reaches the
 * element any more -- exactly what a producer that stops rendering looks like
 * from the page's side, and reversible (unlike track.stop()).
 */
function stallFrames(page: Page): Promise<void> {
  return page.evaluate(() => window.__OWV_LOOPBACK__?.sender.replaceTrack(null));
}

function resumeFrames(page: Page): Promise<void> {
  return page.evaluate(() =>
    window.__OWV_LOOPBACK__?.sender.replaceTrack(window.__OWV_LOOPBACK__.track),
  );
}

function statusColor(page: Page): Promise<string> {
  return page.evaluate(
    () => getComputedStyle(document.getElementById('stream-status') as HTMLElement).color,
  );
}

function statusDisplay(page: Page): Promise<string> {
  return page.evaluate(
    () => getComputedStyle(document.getElementById('stream-status') as HTMLElement).display,
  );
}

/** `performance.now()` of every WebSocket the page has opened so far (#101). */
function socketsOpened(page: Page): Promise<number[]> {
  return page.evaluate(() => window.__OWV_WS_OPENED__ ?? []);
}

function pageNow(page: Page): Promise<number> {
  return page.evaluate(() => performance.now());
}

test.beforeEach(async ({ page }) => {
  test.skip(MODE !== 'stream-only', 'the loopback drives OUR app; usd-viewer is black-box');
  // Setting up the loopback plus waiting for the first decoded frame does not
  // fit the shared 30 s default; the states derived from the app's own timers
  // raise it further per test.
  test.setTimeout(60_000);
  // Every connection attempt the library makes opens a signaling WebSocket, so
  // recording the constructions is a direct view of whether it is still trying
  // (#101). Only the timestamp is recorded: the real socket is built and
  // returned untouched, the same way config-dial.spec.ts wraps it. A console
  // line would be the library's WORDING, which #98 already learned can change
  // underneath a spec without anything else changing.
  await page.addInitScript(() => {
    const opened: number[] = [];
    window.__OWV_WS_OPENED__ = opened;
    const Real = window.WebSocket;
    const Recorded = function (url: string | URL, protocols?: string | string[]) {
      opened.push(performance.now());
      return protocols === undefined ? new Real(url) : new Real(url, protocols);
    } as unknown as typeof WebSocket;
    Recorded.prototype = Real.prototype;
    Object.assign(Recorded, { CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3 });
    window.WebSocket = Recorded;
  });
  await page.goto(BASE_URL, { waitUntil: 'domcontentloaded' });
});

test('the initial readout is visible and carries the stylesheet base styling', async ({
  page,
}) => {
  const status = page.locator('#stream-status');
  await expect(status).toBeVisible();
  // Either the static placeholder in index.html or the dial readout the app
  // writes at DOMContentLoaded -- which one has landed by now is a race, and
  // #63 is the reason it no longer matters: both say the viewer is TRYING.
  // What must never appear before a frame is a claim that it is streaming.
  await expect(status).toHaveText(/^connecting/i);
  await expect(status).not.toContainText(/streaming/i);
  await expect(status).not.toHaveClass(/error/);
  expect(await statusDisplay(page)).not.toBe('none');
  expect(await statusColor(page)).toBe(BASE_COLOR);
});

// The #63 case, and the one no browser test covered: the producer is not there
// at all. No frame ever renders, so nothing hides the readout and the watchdog
// never arms; no session ever starts, so the library's `onStop` never fires and
// the #58 escalation was never armed either. The page used to sit on
// `streaming <server>:<port>` -- styled as success -- indefinitely.
//
// And #101: that readout is a verdict, so it is only true once the library has
// actually stopped trying. Measured with the shipped config before the fix, on
// this same host: "it never started. ... reload" appeared at 20 s, and the
// library went on dialing until 83 s -- five more attempts, each one a real
// socket, behind a message telling the user it was over.
test('a viewer whose producer never answers says so only once nothing is still trying (#63, #101)', async ({
  page,
}) => {
  test.setTimeout(180_000);
  const status = page.locator('#stream-status');

  // Deliberately NO loopback: this is the served app dialing the dead test
  // host, exactly as a viewer opened against a Kit app that is not running.
  await expect(status).toBeVisible();
  await expect(status).toContainText(/connecting to/i);
  await expect(status).not.toContainText(/streaming/i);
  await expect(status).not.toHaveClass(/error/);

  // The library stops trying with no picture: an actionable readout, in the
  // real error colour, instead of a permanent false success.
  await expect(status).toContainText(/no video/i, { timeout: NEVER_STARTED_TIMEOUT_MS });
  const declaredAt = await pageNow(page);
  await expect(status).toContainText(/reload/i);
  await expect(status).not.toContainText(/streaming|waiting|reconnect/i);
  await expect(status).toHaveClass(/error/);
  expect(await statusColor(page)).toBe(ERROR_COLOR);

  // Nothing may still be dialing behind it. The silence is waited out rather
  // than sampled once: right after a verdict the library is, at worst, between
  // two attempts, and only a full interval with no new socket rules that out.
  await page.waitForTimeout(QUIET_AFTER_VERDICT_MS);
  const opened = await socketsOpened(page);
  expect(opened.length, 'the library never dialed, so this proved nothing').toBeGreaterThan(1);
  const afterVerdict = opened.filter((t) => t > declaredAt).map((t) => Math.round(t));
  expect(
    afterVerdict,
    `the library was still dialing after the viewer said it never started ` +
      `(verdict at ${Math.round(declaredAt)} ms)`,
  ).toEqual([]);
});

test('real frames hide the readout through the real stylesheet (#53)', async ({ page }) => {
  const status = page.locator('#stream-status');
  await expect(status).toBeVisible();

  await startLoopback(page);
  await expectFramesFlowing(page);

  // The proof #53 never had: not "the hidden class is in a Set", but that the
  // element the user looks at is actually gone from the page.
  await expect(status).toBeHidden();
  expect(await statusDisplay(page)).toBe('none');
});

test('stalled frames announce the recoverable state, resumed frames clear it (#60, #62, #98)', async ({
  page,
}) => {
  test.setTimeout(90_000);
  const status = page.locator('#stream-status');
  await startLoopback(page);
  await expectFramesFlowing(page);
  await expect(status).toBeHidden();

  await stallFrames(page);

  await expect(status).toBeVisible({ timeout: RECOVERABLE_TIMEOUT_MS });
  await expect(status).toContainText(/reconnect/i);
  // Recoverable, so still the base styling -- not the error red (#57). The
  // reconnect claim is asserted POSITIVELY now: #60 refused the word because
  // the 5.x library had no mid-session reconnect path, and #98's move to
  // ov-web-rtc 6.x gave it one, so the silence became the understatement.
  await expect(status).not.toHaveClass(/error/);
  expect(await statusColor(page)).toBe(BASE_COLOR);

  await resumeFrames(page);

  // A stream that comes back clears the readout again, same as the first frame
  // ever did (#53) -- the watchdog must not leave a stale message over a live
  // picture.
  await expect(status).toBeHidden({ timeout: RECOVERABLE_TIMEOUT_MS });
  expect(await statusDisplay(page)).toBe('none');
});

// #113. The streaming library nulls `#remote-video.srcObject` at the start of
// every session-start attempt, so during a stall against this dead host the
// element is EMPTIED roughly every 12 s, and its decoded-frame counter reads 0
// again. The watchdog compared readings for inequality, so it took that reset
// for frame progress and hid the `reconnecting` readout -- with no frame on
// screen -- until five more still polls announced the stall a second time.
// Recorded on every run of the escalation spec below, on two hosts: readout
// shown at +5.2 s, element emptied at +10.7 s, readout gone at +11.2 s, back
// at +16.2 s.
//
// The emptying is the LIBRARY's own: nothing here touches the element after
// the stall, and the spec fails as vacuous if no `emptied` event arrives.
test('an element the library empties during a stall does not read as a picture (#113)', async ({
  page,
}) => {
  test.setTimeout(90_000);
  const status = page.locator('#stream-status');
  await page.evaluate(() => {
    const video = document.getElementById('remote-video') as HTMLVideoElement;
    const emptied: number[] = [];
    (window as unknown as { __OWV_EMPTIED__: number[] }).__OWV_EMPTIED__ = emptied;
    video.addEventListener('emptied', () => emptied.push(performance.now()));
  });
  const emptiedCount = (): Promise<number> =>
    page.evaluate(
      () => (window as unknown as { __OWV_EMPTIED__: number[] }).__OWV_EMPTIED__.length,
    );

  await startLoopback(page);
  await expectFramesFlowing(page);
  await expect(status).toBeHidden();
  await stallFrames(page);
  await expect(status).toContainText(/reconnect/i, { timeout: RECOVERABLE_TIMEOUT_MS });

  const before = await emptiedCount();
  await expect
    .poll(emptiedCount, {
      message: 'the library never emptied the element during the stall, so this proved nothing',
      timeout: 30_000,
    })
    .toBeGreaterThan(before);

  // Sampled, not looked at once: the defect was the readout DISAPPEARING one
  // poll after the reset, so the hold spans several watchdog polls.
  const holdUntil = Date.now() + 3_000;
  const gone: string[] = [];
  while (Date.now() < holdUntil) {
    if ((await statusDisplay(page)) === 'none') {
      gone.push(`${Math.round(await pageNow(page))} ms`);
    }
    await page.waitForTimeout(100);
  }
  expect(gone, 'the readout vanished over an element with no picture').toEqual([]);
  await expect(status).toContainText(/reconnect/i);
  await expect(status).not.toHaveClass(/error/);
});

test('an unrecovered stall escalates to a distinct terminal state, which a real stream then clears (#57, #58, #62, #73)', async ({
  page,
}) => {
  test.setTimeout(200_000);
  const status = page.locator('#stream-status');
  await startLoopback(page);
  await expectFramesFlowing(page);
  await expect(status).toBeHidden();

  await stallFrames(page);

  await expect(status).toContainText(/reconnect/i, {
    timeout: RECOVERABLE_TIMEOUT_MS,
  });
  const recoverableColor = await statusColor(page);

  // Nothing came back, and the library has stopped trying: the producer is
  // declared gone. This is the state #58 shipped unreachable. Since #101 it is
  // the library's own STOPPED that ends the recoverable state, not a 15 s timer
  // of ours -- which is why this wait is long: the recoverable readout stays up,
  // truthfully, for as long as the library is still dialing the dead host.
  await expect(status).toContainText(/source is gone/i, { timeout: TERMINAL_TIMEOUT_MS });
  await expect(status).toContainText(/reload/i);
  await expect(status).not.toContainText(/reconnect|waiting/i);
  await expect(status).toHaveClass(/error/);

  const terminalColor = await statusColor(page);
  expect(terminalColor).toBe(ERROR_COLOR);
  // Distinguishable at a glance, which is the whole reason the terminal state
  // is a separate state rather than a longer wait.
  expect(terminalColor).not.toBe(recoverableColor);

  // Nothing has come back, so nothing may clear it: the state holds on its own
  // for as long as the picture stays frozen. This is the half of #57 that is
  // still true after #73 -- the readout does not time out, drift or get talked
  // out of itself by the library's retries.
  await page.waitForTimeout(3_000);
  await expect(status).toBeVisible();
  await expect(status).toContainText(/source is gone/i);
  await expect(status).toHaveClass(/error/);

  // And then real frames arrive again (#73). This used to assert the opposite
  // -- that a whole new stream, with the loadeddata / playing events that
  // normally clear the readout, could not clear it -- which is the defect
  // v0.3.0-rc2 hit: a red error over a picture that was visibly playing. The
  // latch outranks the library's CLAIMS, not the media itself.
  //
  // Since #101 this sequence no longer occurs in production: a verdict now
  // means the library has stopped trying -- it said STOPPED, or the viewer
  // stopped it -- so no picture can follow one without a reload. The rule it
  // locks has not gone away, though. "Observation outranks a verdict" is what
  // makes it safe for a library callback to END the recoverable state at all,
  // and this is the one place it is proved against a real element and the real
  // stylesheet rather than a fake.
  //
  // It is a NEW loopback rather than a resumed one on purpose: putting the
  // original track back after it had been cut for the entire escalation window
  // did not restart decoding in the element (observed, not assumed -- the frame
  // counter stayed at zero for 20 s). Handing the page a fresh stream is also
  // the case that actually occurs.
  //
  // Held against teardown (#98). The library nulls `#remote-video.srcObject` at
  // the start of every session-start attempt, which is what
  // `holdAgainstTeardown` exists for, and by this point the viewer has also
  // told it to terminate (#101). Whether terminate tears the element down as
  // well has not been separated out; the hold makes this step independent of
  // it. It ignores teardowns only -- real media still reaches the element, so
  // nothing about the app's own path is faked.
  await startLoopback(page, true);
  await expectFramesFlowing(page);

  await expect(status).toBeHidden({ timeout: RECOVERABLE_TIMEOUT_MS });
  // Held, not looked at once (#113). This used to be a single
  // `statusDisplay` read right after `toBeHidden`, and on a loaded machine it
  // once read `block` -- the readout had come back between two assertions a
  // few milliseconds apart. That is not a race in the test: nothing in the spec
  // runs between them, so the page itself showed the readout again after
  // hiding it. Its source is NOT identified. The flicker this issue did find
  // (the spec above) is the readout vanishing during the stall, not coming
  // back after the new stream; and that failure was seen after #101 had
  // already merged, so it is not the old 15 s timer either. Recorded against
  // the fix, eight runs on two hosts, this step stayed hidden -- which only
  // says the flash is rare, not that it is gone. A single read catches such a
  // flash only by luck and says nothing about it when it does; sampling a
  // window several watchdog polls long catches it whenever it happens, and the
  // failure names the page time and the text that was shown, which is what
  // the next occurrence needs to be traced. That is the opposite of relaxing
  // the check into "eventually hidden".
  const holdUntil = Date.now() + 3_000;
  const reappeared: string[] = [];
  while (Date.now() < holdUntil) {
    if ((await statusDisplay(page)) !== 'none') {
      const text = JSON.stringify((await status.textContent()) ?? '');
      reappeared.push(`${Math.round(await pageNow(page))} ms ${text}`);
    }
    await page.waitForTimeout(100);
  }
  expect(reappeared, 'the readout came back over a picture that was playing').toEqual([]);
});

// The v0.3.0-rc2 failure, at browser level, and what #101 found underneath it.
// On that tag run the producer was not up when the page loaded; the app's
// connect window (#63) declared the attempt failed at 20 s, and the producer
// started delivering ~2 s later. The picture was never in doubt (1920x1080,
// meanLuma 151.99); only the readout was wrong. #73 fixed the symptom, by
// letting real frames withdraw the verdict.
//
// What it did not ask was why a picture could arrive after the viewer had said
// it never would. The library had never stopped trying: measured against
// ov-web-rtc 6.8.2, that window declared at 20 s while the library dialed on
// until 83 s, so the producer at 22 s was picked up by an attempt the viewer
// had already announced as hopeless. With the verdict driven by the library's
// own STOPPED, the case never shows one -- the viewer is still, truthfully,
// connecting when the picture arrives.
//
// This REPLACES the spec that used to sit here, "a producer that starts after
// the connect window has elapsed clears the readout". Its premise -- a verdict
// shown while the producer could still arrive -- is the defect, so it is gone
// rather than kept and weakened. The rule that spec proved (observation
// outranks a verdict) is still proved, by the escalation spec above.
test('a producer that starts while the library is still retrying is picked up with no verdict in between (#73, #101)', async ({
  page,
}) => {
  test.setTimeout(120_000);
  const status = page.locator('#stream-status');

  // No loopback yet: the served app is dialing the dead test host. Sampled the
  // whole way, because the defect was a verdict that APPEARED and was later
  // withdrawn -- a single look at the end would miss it entirely.
  const startedAt = Date.now();
  const verdicts: string[] = [];
  while (Date.now() - startedAt < LATE_PRODUCER_MS) {
    if (await status.evaluate((el) => el.classList.contains('error'))) {
      const at = ((Date.now() - startedAt) / 1000).toFixed(1);
      verdicts.push(`+${at}s ${JSON.stringify((await status.textContent()) ?? '')}`);
    }
    await page.waitForTimeout(250);
  }
  expect(verdicts, 'a verdict was shown while the library was still retrying').toEqual([]);
  await expect(status).toContainText(/connecting to/i);

  // The stream starts late. Nothing else changes -- no reload, no retry driven
  // from the test, just media arriving on the element. Held against teardown
  // because the library is, by design, still attempting at this point, and it
  // nulls `#remote-video.srcObject` at the start of every attempt (#98).
  await startLoopback(page, true);
  await expectFramesFlowing(page);

  await expect(status).toBeHidden({ timeout: RECOVERABLE_TIMEOUT_MS });
  expect(await statusDisplay(page)).toBe('none');
  await expect(status).not.toHaveClass(/error/);
});

// #75, and the reason this file is where it had to be proved: the claims are
// REAL here. The page dials the dead test host, so the streaming library keeps
// retrying on its own -- against this black-holed address, an attempt every
// ~12 s (#101 measured it: ~10 s of internal sign-in timeout plus the 2 s
// reconnect delay) -- and every one of those retries calls `onStart`, which
// the app maps onto connecting().
// No test-only seam manufactures the claim; the only thing the harness does is
// keep the picture alive across the library's teardown of the element.
//
// Measured on this harness before the fix: the retry at +5.8 s repainted
// `connecting to <server>:<port>...` over an element decoding at ~30 fps, it
// stood for 20.0 s (the whole connect window), the window then painted a red
// `no video from the source -- it never started` over the same picture at 683
// decoded frames and climbing, and #73's recovery watch withdrew that ~1.0 s
// later -- after which the next retry started the cycle again, roughly every
// 30 s. Held here for a full 30 s, which spans two to three real session-start
// attempts.
test('a session-start retry cannot repaint over a live picture (#75)', async ({ page }) => {
  test.setTimeout(120_000);
  const status = page.locator('#stream-status');

  // The library announces each session-start attempt on the console. Counting
  // them is what keeps this spec from passing vacuously: if the library made no
  // attempt during the hold, nothing claimed anything and a hidden readout
  // would prove nothing.
  const attempts: string[] = [];
  const startedAt = Date.now();
  const at = (): string => `+${((Date.now() - startedAt) / 1000).toFixed(1)}s`;
  // Matched on 'connection attempt', which covers BOTH of 6.x's lines --
  // "Initial connection attempt" and "Reconnection attempt (N of M)". The
  // previous matcher was the 5.6.0 wording, 'initializing signaling
  // connection', which ov-web-rtc 6.8.2 does not emit at all (grepped: 1 hit in
  // the 5.6.0 bundle, 0 in 6.8.2), so the poll below timed out having counted
  // nothing and the spec failed over its own instrumentation (#98).
  page.on('console', (msg) => {
    if (/connection attempt/i.test(msg.text())) {
      attempts.push(at());
    }
  });

  // Wait for the library's first attempt before handing it media: it nulls
  // #remote-video.srcObject while constructing, before any loopback of ours
  // could hold the element.
  await expect
    .poll(() => attempts.length, {
      message: 'the streaming library never attempted a session start',
      timeout: 30_000,
    })
    .toBeGreaterThan(0);

  await startLoopback(page, true);
  await expectFramesFlowing(page);
  await expect(status).toBeHidden();

  const framesBefore = await framesRendered(page);
  const attemptsBefore = attempts.length;
  const holdUntil = Date.now() + 30_000;
  const reappeared: string[] = [];
  while (Date.now() < holdUntil) {
    if ((await statusDisplay(page)) !== 'none') {
      reappeared.push(`${at()} ${JSON.stringify((await status.textContent()) ?? '')}`);
    }
    await page.waitForTimeout(250);
  }

  // The harness kept its side of the bargain -- real frames throughout, and
  // real claims arriving over them -- so a hidden readout means what it says.
  expect(
    await framesRendered(page),
    'the loopback stopped delivering frames, so this spec proved nothing',
  ).toBeGreaterThan(framesBefore);
  expect(
    attempts.length,
    'the library made no session-start attempt during the hold, so nothing claimed anything',
  ).toBeGreaterThan(attemptsBefore);

  expect(
    reappeared,
    `the readout reappeared over a picture that was playing: ${reappeared.join(' | ')}`,
  ).toEqual([]);
});
