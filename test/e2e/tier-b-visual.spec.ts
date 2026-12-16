// Tier B visual acceptance -- a REAL Kit producer, the real viewer, real frames (#48).
//
// This is the last piece of "CI proves there is actually a picture, so a human
// never has to look at the browser again". Everything below Tier B stops one
// step short of that claim:
//   - the bats specs prove the entrypoint renders the right values;
//   - config-dial.spec.ts proves the booted bundle DIALS them (dead host);
//   - status-loopback.spec.ts proves the viewer REACTS correctly to media, but
//     the media is a canvas the spec itself paints -- it proves the reaction,
//     not the picture.
// Here the media comes from a real Kit: NVIDIA's official Isaac Sim image,
// pinned by digest, running this repo's own scene,
// test/e2e/producer/tier_b_producer.py (#103; until then the scene was baked
// into the isaac repo's `isaac-stream-source` image). The
// scene is deterministic -- DomeLight + DistantLight over a 12x12 procedurally
// built checkerboard floor, fixed camera, RTX auto-exposure disabled -- chosen
// precisely so a connecting browser always gets a NON-BLACK frame. A black
// frame here is therefore a real failure, not scene luck.
//
// The five things asserted, in order, against ONE session in ONE test:
//   1. an RTCPeerConnection reaches connectionState 'connected'
//   2. a remote track arrives
//   3. #remote-video reports videoWidth > 0 and decodes frames
//   4. a frame sampled off the element is NOT BLACK
//   5. the readout clears itself because a real picture rendered -- the same
//      #53 code path status-loopback drives with a synthetic stream, here
//      closed against a real one.
// One test rather than five is a hard requirement, not a preference; see the
// comment above the test for what happened when they were five.
//
// SCOPE: `stream-only` is the only app this image serves (the upstream sample
// was removed, see #37), so it is the only one this spec covers.
//
// WHERE IT RUNS: never per-PR and never on a hosted runner. `run-tier-b.sh`
// drives it inside the `e2e-test` image against a producer container on a GPU
// host; `script/ci/tier_b_visual_e2e.sh` orchestrates both. Its own Playwright
// project (`chromium-tier-b`) so the Chromium switches it needs cannot change
// how the per-PR suites launch.
import { test, expect, type Page } from '@playwright/test';
import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
// `with { type: 'json' }` 不能省：Node 的 ESM 載入器拒絕沒有 import attribute
// 的 JSON 模組（`needs an import attribute of "type: json"`）。
import visualThresholds from '../../script/ci/visual_thresholds.json' with { type: 'json' };
// producer 消失判定的偵測容忍來源，driver 複查時讀同一份檔 (owv#237)。
import producerLossLimits from '../../script/ci/producer-loss-limits.json' with { type: 'json' };
// 哪一個 session 算可用，由 tier-b-warmup.mjs 決定，並由 tier-b-warmup.test.mjs
// 以實際 run 的讀數驗證（#126）。
// owv#242: buildAttestation is a pure function so a hosted test can feed its
// output to the verifier.
import { buildAttestation, isPicture, warmUpSession } from './tier-b-warmup.mjs';
// owv#143: the verdict also needs the known-colour patch; the reducer is the
// shared one, injected into the page as source so browser and unit test run
// the same code.
import { isPatchPixel, isVerifiedPicture, reduceFrame } from './tier-b-warmup.mjs';
// producer 消失階段的判定與逾時預算 (owv#198)。
import { detectionToleranceMs, judgeProducerLoss, pollUntil, producerLossBudgetMs, toObservation } from './tier-b-producer-loss.mjs';
import { recordPictureEvidence } from './tier-b-picture-evidence.mjs';
import { captureStatusEvidence } from './tier-b-status-evidence.mjs';
import { captureWindow } from './tier-b-window-capture.mjs';
import { parseXvfbScreen } from './tier-b-screen.mjs';
import { runStatsWindow, statsWindowBudgetMs } from './tier-b-webrtc-stats.mjs';

const BASE_URL = process.env.OWV_BASE_URL || 'http://127.0.0.1:5174';
const ARTIFACT_DIR = process.env.OWV_ARTIFACT_DIR || '';
// 從 stop 起算的 elapsedMs 要容忍 app 偵測 producer 消失所需的時間 (owv#237)。
const LOSS_TOLERANCE_MS = detectionToleranceMs(producerLossLimits);

// Kit is already up and its scene built before the browser starts (the
// orchestrator waits for the producer's own scene-ready marker), so these
// windows cover the signaling handshake plus the first encoded frame, not an
// Isaac boot.
const CONNECT_TIMEOUT_MS = 120_000;
const FRAME_TIMEOUT_MS = 120_000;

// Bounded session warm-up, for a REPRODUCIBLE producer-side defect: the FIRST
// WebRTC session against a freshly booted producer never delivers video. Held
// one producer up and connected three browsers to it in sequence:
//   attempt 1: videoWidth stayed 0 for 60 s, 0 decoded frames, 22 session-start
//              retries from the library
//   attempt 2: 3461 frames in 60 s, 1920x1080, mean luma 152.3
//   attempt 3: 3525 frames in 60 s, 1920x1080, mean luma 152.3
// Same producer, same flags, only the ordinal differs -- and it is the same
// family isaac#233 opened ("a Kit that boots, opens the signaling socket, and
// then dies the moment a real client attaches"). Filed upstream; tracked in the
// PR. So the single test below reloads -- each reload is a NEW session --
// until frames actually flow AND carry a picture, then asserts against that
// session. Advancing frames alone are not enough (#126): a session that
// delivered advancing BLACK frames was accepted, then died
// (SERVER_DISCONNECTED; the producer logged NVST_R_BUSY when the viewer
// reconnected), and the picture poll sampled 0x0 for 120 s with sessions still
// in hand. The decision is in tier-b-warmup.mjs, unit-tested against that
// run's readings.
//
// This CANNOT hide a real regression: a producer that never delivers a picture
// exhausts the attempts and fails that test, which IS the whole gate. It only
// declines to call the known first-session defect a viewer bug. Every attempt
// is logged so a run that suddenly needs more of them is visible.
//
// (The warm-up was a `beforeAll` fixture over five specs once; it is now inline
// in one test, for the reason recorded above the test itself -- this page
// cannot hold a live WebRTC session across test boundaries.)
//
// SIX attempts, up from four, since the producer became NVIDIA's official
// image (#103). There the first two or three sessions deliver nothing:
// across five runs the first streaming session was the 3rd, 3rd, 3rd, 3rd and
// 4th (mean luma 151.8 every time). The 4th is the old cap -- one more slow
// session and a working producer fails the gate. Six leaves two in hand, at a
// worst-case cost of one more minute on a run that is failing anyway.
const MAX_SESSION_ATTEMPTS = 6;
const SESSION_ATTEMPT_TIMEOUT_MS = 30_000;
// Gap between the two frame-counter reads that decide whether frames are
// ADVANCING rather than merely present. One second is far longer than a 60 fps
// inter-frame gap, so a live stream always moves the counter across it.
const FRAME_PROGRESS_SAMPLE_MS = 1_000;

// Non-black thresholds, on 0..255 Rec.709 luma. Deliberately loose: the point
// is "a picture arrived", not "the picture is exactly the reference scene", and
// an over-tight threshold would make a codec keyframe delay look like a bug.
// The lit checkerboard covers most of the frame, so a genuine render clears all
// three by a wide margin while a black or single-flat-colour frame clears none.
const MIN_MEAN_LUMA = visualThresholds.minMeanLuma;
const MIN_MAX_LUMA = visualThresholds.minMaxLuma;
const MIN_BRIGHT_FRACTION = visualThresholds.minBrightFraction;
const MIN_PATCH_FRACTION = visualThresholds.minPatchFraction;
const BRIGHT_PIXEL_LUMA = 16;
// Width the frame is downscaled to before it is read back. See sampleFrame:
// reading a full 1080p frame back on the main thread is enough to break the
// stream being measured.
const SAMPLE_WIDTH = 320;
// Poll interval for the frame sampler, for the same reason. Playwright's
// default ramp starts at 100 ms, which is far more often than a "has a picture
// arrived yet" question needs and hard enough on a headless decoder to change
// the answer.
const SAMPLE_INTERVAL_MS = 1_000;

interface PeerRecord {
  states: string[];
  tracks: number;
  connected: boolean;
}

interface FrameStats {
  width: number;
  height: number;
  meanLuma: number;
  maxLuma: number;
  brightFraction: number;
  patchFraction: number;
  sampled: number;
}

declare global {
  interface Window {
    __OWV_TIERB__: PeerRecord;
    __OWV_TIERB_PEERS__: RTCPeerConnection[];
    __OWV_TIERB_STATS_PEER__?: RTCPeerConnection;
  }
}

/**
 * Record what the streaming library's peer connection actually does.
 *
 * Installed via addInitScript, so it is in place before any app script runs.
 * The library owns the RTCPeerConnection and exposes none of it, so the only
 * honest way to assert "the peer connection reached connected and a remote
 * track arrived" is to observe the constructor. The real object is still built
 * and returned untouched -- this observes, it does not substitute.
 */
async function installPeerRecorder(page: Page): Promise<void> {
  await page.addInitScript(() => {
    window.__OWV_TIERB__ = { states: [], tracks: 0, connected: false };
    window.__OWV_TIERB_PEERS__ = [];

    const RealRTC = window.RTCPeerConnection;
    const WrappedRTC = function (this: unknown, config?: RTCConfiguration) {
      const pc = new RealRTC(config);
      window.__OWV_TIERB_PEERS__.push(pc);
      const note = (): void => {
        try {
          window.__OWV_TIERB__.states.push(pc.connectionState);
          if (pc.connectionState === 'connected') {
            window.__OWV_TIERB__.connected = true;
          }
        } catch {
          /* recording must never break the app */
        }
      };
      pc.addEventListener('connectionstatechange', note);
      pc.addEventListener('track', () => {
        try {
          window.__OWV_TIERB__.tracks += 1;
        } catch {
          /* recording must never break the app */
        }
      });
      note();
      return pc;
    } as unknown as typeof RTCPeerConnection;
    WrappedRTC.prototype = RealRTC.prototype;
    // Carry the statics (generateCertificate and friends) so the library can
    // still reach anything it reads off the constructor.
    for (const key of Object.getOwnPropertyNames(RealRTC)) {
      if (key === 'prototype' || key === 'length' || key === 'name') {
        continue;
      }
      try {
        Object.defineProperty(
          WrappedRTC,
          key,
          Object.getOwnPropertyDescriptor(RealRTC, key) as PropertyDescriptor,
        );
      } catch {
        /* skip non-redefinable statics */
      }
    }
    window.RTCPeerConnection = WrappedRTC;
  });
}

function createStatsSampler(page: Page) {
  let firstSample = true;
  return async () => {
    const entries = await page.evaluate(async (pinPeer) => {
      if (pinPeer) {
        const video = document.getElementById('remote-video');
        const stream = video instanceof HTMLVideoElement ? video.srcObject : null;
        const track = stream instanceof MediaStream ? stream.getVideoTracks()[0] : undefined;
        if (track?.readyState !== 'live') {
          throw new Error('#remote-video has no live video track');
        }

        window.__OWV_TIERB_STATS_PEER__ = window.__OWV_TIERB_PEERS__.find((pc) =>
          pc.getReceivers().some((receiver) => receiver.track?.id === track.id),
        );
      }
      const peer = window.__OWV_TIERB_STATS_PEER__;
      if (!peer) {
        throw new Error('No pinned peer connection for the #remote-video track');
      }

      const report = await peer.getStats();
      return Array.from(report.entries());
    }, firstSample);
    firstSample = false;
    return entries;
  };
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

/**
 * Sample the CURRENT picture off #remote-video and reduce it to luma stats.
 *
 * drawImage from a MediaStream-backed element does not taint the canvas (no
 * origin is involved), so getImageData is readable.
 *
 * The picture is DOWNSCALED to SAMPLE_WIDTH before the read, and that is not a
 * micro-optimisation -- it is required for the test to be non-destructive.
 * Kit negotiates 1920x1080; reading that back is an ~8 MB getImageData per
 * sample, on the main thread, in a headless browser whose GL is SwiftShader.
 * Polling it at Playwright's default ramp (from 100 ms) starved the decode
 * pipeline until the streaming library gave up with `Stream disconnected from
 * server, FrameGrabFailed.` -- the harness killed the very stream it was
 * measuring, and then correctly reported black frames. Observed, twice, before
 * this downscale and the 1 s poll interval below. drawImage does the scaling
 * on the way in, so the read is ~230 KB and the luma statistics are unchanged
 * for a "is there a picture" question. `width`/`height` are still reported from
 * the SOURCE video so the stats say what actually arrived.
 */
function sampleFrame(page: Page): Promise<FrameStats> {
  return page.evaluate(
    ({ brightPixelLuma, sampleWidth, thresholds, reduceSource }) => {
      const video = document.getElementById('remote-video') as HTMLVideoElement;
      const empty = {
        width: video.videoWidth,
        height: video.videoHeight,
        meanLuma: 0,
        maxLuma: 0,
        brightFraction: 0,
        patchFraction: 0,
        sampled: 0,
      };
      if (video.videoWidth === 0 || video.videoHeight === 0) {
        return empty;
      }
      const canvas = document.createElement('canvas');
      canvas.width = Math.min(sampleWidth, video.videoWidth);
      canvas.height = Math.max(
        1,
        Math.round((canvas.width * video.videoHeight) / video.videoWidth),
      );
      const ctx = canvas.getContext('2d', { willReadFrequently: true });
      if (!ctx) {
        return empty;
      }
      ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
      const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height);
      // Every 7th pixel: prime, so a checkerboard cannot alias onto only its
      // dark squares, and still thousands of samples at this size.
      const reduce = new Function(`${reduceSource}\nreturn reduceFrame;`)() as typeof reduceFrame;
      return {
        ...reduce(data, thresholds, brightPixelLuma, 7),
        width: video.videoWidth,
        height: video.videoHeight,
      };
    },
    {
      brightPixelLuma: BRIGHT_PIXEL_LUMA,
      sampleWidth: SAMPLE_WIDTH,
      thresholds: visualThresholds,
      reduceSource: `${isPatchPixel.toString()}\n${reduceFrame.toString()}`,
    },
  );
}

/** Persist evidence a human (or a CI artifact browser) can look at afterwards. */
function saveArtifact(name: string, body: string | Buffer): void {
  if (!ARTIFACT_DIR) {
    return;
  }
  try {
    mkdirSync(ARTIFACT_DIR, { recursive: true });
    writeFileSync(join(ARTIFACT_DIR, name), body);
  } catch (err) {
    // Evidence is a nice-to-have; never fail the acceptance over a mount.
    // eslint-disable-next-line no-console
    console.log(`[tier-b] could not write ${name}: ${String(err)}`);
  }
}


// ONE test that owns ONE session from connect to teardown, deliberately.
//
// This started as five specs in a describe.serial sharing a page built in
// beforeAll, which reads better but does not work: the stream froze after a
// single frame every time, while a standalone single-test probe against the
// same producer, same image and same flags streamed 3500 frames at 1920x1080
// with a mean luma of 152 for a full minute. Whatever the test runner does
// around test boundaries, this page cannot hold a live WebRTC session across
// them -- so the structure that demonstrably holds a stream is the one used,
// and the five assertions live inside it in order. Nothing was weakened to get
// here: every threshold is what it was, and the picture assertion is still the
// one that decides the run.
test('a real Kit producer renders a real, non-black picture in a real browser', async ({ browser }, testInfo) => {
  test.setTimeout(
    // The sampling after the stop runs to 120_000 + tolerance (sampleBudgetMs below).
    MAX_SESSION_ATTEMPTS * SESSION_ATTEMPT_TIMEOUT_MS + FRAME_TIMEOUT_MS + 120_000 +
      producerLossBudgetMs({ deadlineMs: 120_000, stopWaitMs: 60_000, marginMs: 30_000 })
      + LOSS_TOLERANCE_MS + statsWindowBudgetMs(visualThresholds),
  );

  const page = await browser.newPage();
  // Forward only what a failure report needs. The streaming library emits a
  // JSON line per signaling message -- thousands of them -- and piping that
  // firehose across CDP is both unreadable and more main-thread work on a page
  // whose decode budget is the thing under test.
  page.on('console', (msg) => {
    const text = msg.text();
    if (msg.type() === 'error' || /\[stream\]|FrameGrab|Terminated|disconnect/i.test(text)) {
      // eslint-disable-next-line no-console
      console.log(`[tier-b][page:${msg.type()}] ${text.slice(0, 300)}`);
    }
  });
  await installPeerRecorder(page);

  try {
    // --- Session warm-up (bounded, logged) ---------------------------------
    // addInitScript re-runs on every navigation, so each attempt starts with a
    // clean recorder and everything asserted below belongs to the session that
    // actually carried a picture.
    const startedAt = Date.now();
    let statusEvidenceCaptured = false;
    const session = await warmUpSession({
      maxAttempts: MAX_SESSION_ATTEMPTS,
      attemptWindowMs: SESSION_ATTEMPT_TIMEOUT_MS,
      thresholds: visualThresholds,
      openSession: async () => {
        await page.goto(BASE_URL, { waitUntil: 'domcontentloaded' });
        if (ARTIFACT_DIR && testInfo.project.name === 'chromium-tier-b-headed' && !statusEvidenceCaptured) {
          statusEvidenceCaptured = true;
          await captureStatusEvidence({
            page,
            capture: captureWindow,
            display: process.env.DISPLAY ?? '',
            artifactDir: ARTIFACT_DIR,
            screen: parseXvfbScreen(process.env.OWV_XVFB_SCREEN),
          });
        }
      },
      observe: async () => {
        await page.waitForTimeout(FRAME_PROGRESS_SAMPLE_MS);
        return { frames: await framesRendered(page), stats: await sampleFrame(page) };
      },
      // eslint-disable-next-line no-console
      log: (line: string) => console.log(`[tier-b] ${line}`),
    });
    const flowing = session !== null;
    expect(
      flowing,
      `no session delivered ADVANCING frames carrying a picture in ${MAX_SESSION_ATTEMPTS} ` +
        `attempts of ${SESSION_ATTEMPT_TIMEOUT_MS} ms -- the producer is not streaming a picture`,
    ).toBe(true);

    // --- 1. the library's peer connection reached `connected` --------------
    await expect
      .poll(() => page.evaluate(() => window.__OWV_TIERB__.connected), {
        message:
          'no RTCPeerConnection reached connectionState "connected" -- the ' +
          'browser never completed the WebRTC handshake with the producer',
        timeout: CONNECT_TIMEOUT_MS,
      })
      .toBe(true);

    const record = await page.evaluate(() => window.__OWV_TIERB__);
    // eslint-disable-next-line no-console
    console.log(`[tier-b] connectionState sequence: ${record.states.join(' -> ')}`);
    expect(record.states, 'observed connection states').toContain('connected');

    // --- 2. a remote track arrived from the producer -----------------------
    await expect
      .poll(() => page.evaluate(() => window.__OWV_TIERB__.tracks), {
        message: 'the peer connection never received a remote track',
        timeout: 60_000,
      })
      .toBeGreaterThan(0);

    // --- 3. the element has real dimensions and is decoding ----------------
    await expect
      .poll(
        () =>
          page.evaluate(
            () => (document.getElementById('remote-video') as HTMLVideoElement).videoWidth,
          ),
        {
          message: 'video.videoWidth stayed 0 -- no decoded video reached the element',
          timeout: FRAME_TIMEOUT_MS,
        },
      )
      .toBeGreaterThan(0);

    await expect
      .poll(() => framesRendered(page), {
        message: '#remote-video never decoded a frame',
        timeout: 60_000,
      })
      .toBeGreaterThan(0);

    // --- 4. the frame is NOT BLACK -- the assertion the issue exists for ----
    let stats: FrameStats = {
      width: 0,
      height: 0,
      meanLuma: 0,
      maxLuma: 0,
      brightFraction: 0,
      patchFraction: 0,
      sampled: 0,
    };
    // Poll rather than sample once: a decoded frame can legitimately land
    // before the first keyframe has painted anything. Every sample is logged --
    // when this fails at 3am the question is always "black, or no frame at all,
    // or did the stream die first", and the sequence of readings answers it
    // without a rerun.
    await expect
      .poll(
        async () => {
          stats = await sampleFrame(page);
          // eslint-disable-next-line no-console
          console.log(
            testInfo.project.name === 'chromium-tier-b-headed'
              ? `[tier-b-headed] sample: ${JSON.stringify(stats)}`
              : `[tier-b] sample: ${JSON.stringify(stats)}`,
          );
          return isPicture(stats, visualThresholds);
        },
        {
          message:
            'every sampled frame was black -- a browser connected and decoded ' +
            'video, but no picture was in it',
          timeout: FRAME_TIMEOUT_MS,
          intervals: [SAMPLE_INTERVAL_MS],
        },
      )
      .toBe(true);
    const firstFrameElapsedMs = Date.now() - startedAt;

    // The last boot phase (#147): the moment the first frame WITH A PICTURE
    // was sampled. The driver reads this line back out of this container's
    // output (script/ci/tier_b_boot_phases.sh), and tier_b_boot_phases.bats
    // checks the two agree on its exact shape.
    if (testInfo.project.name === 'chromium-tier-b') {
      // eslint-disable-next-line no-console
      console.log(`[tier-b] first frame at ${new Date().toISOString()}`);
      // eslint-disable-next-line no-console
      console.log(`[tier-b] frame stats: ${JSON.stringify(stats)}`);
      saveArtifact('tier-b-frame-stats.json', JSON.stringify(stats, null, 2));
      saveArtifact('tier-b-frame.png', await page.screenshot({ fullPage: false }));
    }

    expect(stats.width, 'sampled frame width').toBeGreaterThan(0);
    expect(stats.height, 'sampled frame height').toBeGreaterThan(0);
    expect(stats.meanLuma, 'mean luma of the sampled frame').toBeGreaterThanOrEqual(
      MIN_MEAN_LUMA,
    );
    expect(stats.maxLuma, 'brightest sampled pixel').toBeGreaterThanOrEqual(MIN_MAX_LUMA);
    expect(
      stats.brightFraction,
      'fraction of sampled pixels above the black floor',
    ).toBeGreaterThanOrEqual(MIN_BRIGHT_FRACTION);
    // owv#143: a lit picture is not enough, it must be THIS scene (patch).
    expect(
      stats.patchFraction,
      'fraction of sampled pixels in the known-colour patch',
    ).toBeGreaterThanOrEqual(MIN_PATCH_FRACTION);
    expect(
      isVerifiedPicture(stats, visualThresholds),
      'lit picture with the known-colour patch',
    ).toBe(true);

    if (ARTIFACT_DIR) {
      const evidence = await recordPictureEvidence({
        projectName: testInfo.project.name,
        capture: captureWindow,
        display: process.env.DISPLAY ?? '',
        artifactDir: ARTIFACT_DIR,
        stats,
        elapsedMs: firstFrameElapsedMs,
      });
      if (!evidence.continueToAttestation) {
        // eslint-disable-next-line no-console
        console.log(`[tier-b-headed] first frame elapsedMs=${firstFrameElapsedMs} stats: ${JSON.stringify(stats)}`);
        return;
      }
    }

    // --- 5. the readout cleared because a REAL picture rendered (#53) ------
    const status = page.locator('#stream-status');
    await expect(status).toBeHidden({ timeout: 30_000 });
    expect(
      await page.evaluate(
        () => getComputedStyle(document.getElementById('stream-status') as HTMLElement).display,
      ),
    ).toBe('none');

    const sample = createStatsSampler(page);
    const statsVerdict = await runStatsWindow({
      sample,
      wait: (ms: number) => page.waitForTimeout(ms),
      writeEvidence: (evidence: unknown) => {
        saveArtifact('tier-b-webrtc-stats.json', JSON.stringify(evidence, null, 2));
        // eslint-disable-next-line no-console
        console.log(`[tier-b] webrtc-stats: ${JSON.stringify(evidence)}`);
      },
      thresholds: { ...visualThresholds },
      // eslint-disable-next-line no-console
      log: (line: string) => console.log(`[tier-b] ${line}`),
    });
    expect(statsVerdict.failures, 'webrtc inbound video getStats verdict').toEqual([]);

    // --- 6. leave evidence the publisher can require -----------------------
    //
    // Everything above happened inside a browser that no later job can see.
    // Review round 8 showed the job's exit status is not enough on its own:
    // five different single-step edits to main.yaml make `tier-b-visual-e2e`
    // report success without this spec ever running, and the workflow text
    // that results is indistinguishable from a real run. So a real run leaves
    // something behind that a fake one cannot: the frame it actually sampled,
    // bound to the commit and run being published.
    //
    // script/ci/verify_tier_b_attestation.py re-checks these numbers and the
    // binding, and publish-image refuses to push without that check having
    // passed.
    //
    // NOT written through saveArtifact(): that helper swallows write errors
    // because a missing screenshot must never fail an otherwise good run. The
    // opposite is true here. If this cannot be written, the gate downstream
    // cannot tell "no picture" from "could not record the picture", and the
    // whole point is that those two must never look alike -- so a failure to
    // write is a failure of the acceptance.
    const attestation = buildAttestation(stats, process.env);
    if (!ARTIFACT_DIR) {
      throw new Error(
        'OWV_ARTIFACT_DIR is unset: the acceptance cannot record the frame it saw, ' +
          'and an unrecorded picture is not a verified picture',
      );
    }
    mkdirSync(ARTIFACT_DIR, { recursive: true });
    writeFileSync(
      join(ARTIFACT_DIR, 'tier-b-attestation.json'),
      JSON.stringify(attestation, null, 2),
    );
    // eslint-disable-next-line no-console
    console.log(`[tier-b] attestation: ${JSON.stringify(attestation)}`);
    // The picture is verified and recorded: tell the host driver the stream is
    // stable so it may stop the producer (owv#198). Written only after the
    // attestation so the stop cannot precede a verified frame.
    writeFileSync(join(ARTIFACT_DIR, 'producer-loss-ready'), '');

    // --- 7. producer disappears mid-stream (owv#198) ----------------------
    //
    // The host driver stops the producer container once it sees the ready
    // file and then creates `producer-stopped`. From that moment the viewer
    // status must show reconnecting first and reach the terminal state within
    // the deadline. The whole ordered sample goes to the judge; the verdict is
    // handed back as producer-loss.json for the driver to re-check.
    await pollUntil(() => existsSync(join(ARTIFACT_DIR, 'producer-stopped')), {
      timeoutMs: 60_000,
      intervalMs: 500,
    });
    // owv#260: the origin of every elapsed figure below is the moment this spec
    // first observed the producer-stopped marker, up to one 500 ms poll after
    // the driver created it (which itself follows docker stop returning).
    const stoppedAt = Date.now();
    const observations: Array<{ t: number; text: string; error: boolean }> = [];
    const sampleBudgetMs = 120_000 + LOSS_TOLERANCE_MS + 30_000;
    let lossVerdict = { ok: false, sequence: [] as string[], elapsedMs: null as number | null, toleranceMs: 0, reason: '' };
    for (;;) {
      const sample = await page.evaluate(() => {
        const el = document.getElementById('stream-status') as HTMLElement | null;
        return {
          text: el ? (el.textContent ?? '') : '',
          hidden: el
            ? el.classList.contains('hidden') || getComputedStyle(el).display === 'none'
            : true,
          error: el ? el.classList.contains('error') : false,
        };
      });
      const t = Date.now() - stoppedAt;
      observations.push(toObservation(sample, t));
      lossVerdict = judgeProducerLoss(observations, { toleranceMs: LOSS_TOLERANCE_MS });
      if (lossVerdict.sequence.includes('terminal') || t > sampleBudgetMs) break;
      await page.waitForTimeout(250);
    }
    writeFileSync(
      join(ARTIFACT_DIR, 'producer-loss.json'),
      JSON.stringify({
        sequence: lossVerdict.sequence,
        elapsedMs: lossVerdict.elapsedMs,
        toleranceMs: lossVerdict.toleranceMs,
        ok: lossVerdict.ok,
      }),
    );
    // eslint-disable-next-line no-console
    console.log(`[tier-b] producer-loss (elapsedMs since producer-stopped): ${JSON.stringify(lossVerdict)}`);
    expect(lossVerdict.ok, lossVerdict.reason).toBe(true);
  } finally {
    await page.close();
  }
});
