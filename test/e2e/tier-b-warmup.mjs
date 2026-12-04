// Tier B session warm-up, as a pure function of what the page reports (#126).
//
// tier-b-visual.spec.ts opens a session, watches it, and reloads into a new
// session until one is usable. WHICH session counts as usable is the decision
// that decides the run, so it lives here, away from Playwright, where
// tier-b-warmup.test.mjs can drive it with what real runs actually observed.
// The spec supplies the two page-facing callbacks; nothing in this file
// touches a browser.
//
// Plain ESM with JSDoc rather than TypeScript: the same file is imported by
// the spec (Playwright transpiles the spec, not this) and run by `node --test`
// in the devel-test image, where there is no TypeScript toolchain.

/**
 * @typedef {object} FrameStats
 * @property {number} width
 * @property {number} height
 * @property {number} meanLuma
 * @property {number} maxLuma
 * @property {number} brightFraction
 * @property {number} patchFraction
 * @property {number} sampled
 */

/**
 * @typedef {object} Thresholds  script/ci/visual_thresholds.json
 * @property {number} minMeanLuma
 * @property {number} minMaxLuma
 * @property {number} minBrightFraction
 * @property {[number, number, number]} patchColor
 * @property {number} patchTolerance
 * @property {number} minPatchFraction
 */

/**
 * @typedef {object} Observation  one reading of #remote-video
 * @property {number} frames  getVideoPlaybackQuality().totalVideoFrames
 * @property {FrameStats} stats  the luma reduction of the current picture
 */

/**
 * Whether a sampled frame is a picture rather than black.
 *
 * The warm-up and the spec's picture poll use only brightness to judge session health,
 * while the spec's final assertion also requires the known-colour patch via
 * `isVerifiedPicture`.
 *
 * Deliberately luma-only (owv#143): this judges whether a SESSION is healthy,
 * and reloading cannot turn a wrong scene into the right one. The known-colour
 * patch is required by `isVerifiedPicture`, which the spec's final assertion
 * and the verifier apply; a session showing a picture without the patch passes
 * the poll and then fails the final assertion, instead of being reloaded.
 *
 * @param {FrameStats} stats
 * @param {Thresholds} thresholds
 * @return {boolean}
 */
export function isPicture(stats, thresholds) {
  return stats.meanLuma >= thresholds.minMeanLuma && stats.maxLuma >= thresholds.minMaxLuma;
}

/**
 * Whether one pixel is the known-colour patch: every channel within
 * `patchTolerance` (Chebyshev distance) of `patchColor`, so stream-compression
 * colour shift does not hide the patch (owv#143).
 *
 * @param {number} r
 * @param {number} g
 * @param {number} b
 * @param {Thresholds} thresholds
 * @return {boolean}
 */
export function isPatchPixel(r, g, b, thresholds) {
  const [pr, pg, pb] = thresholds.patchColor;
  const tol = thresholds.patchTolerance;
  return Math.abs(r - pr) <= tol && Math.abs(g - pg) <= tol && Math.abs(b - pb) <= tol;
}

/**
 * Reduce an RGBA buffer to FrameStats, looking at every `stride`-th pixel.
 * Shared by the spec (injected into the page) and the unit tests, so the
 * browser and the test run the same code (owv#143).
 *
 * @param {ArrayLike<number>} rgba
 * @param {Thresholds} thresholds
 * @param {number} brightPixelLuma  luma above which a pixel counts as bright
 * @param {number} stride  pixel step between samples
 * @return {FrameStats}  width/height are 0; the caller knows the source size
 */
export function reduceFrame(rgba, thresholds, brightPixelLuma, stride) {
  let sum = 0;
  let bright = 0;
  let max = 0;
  let patch = 0;
  let sampled = 0;
  for (let i = 0; i < rgba.length; i += 4 * stride) {
    const r = rgba[i];
    const g = rgba[i + 1];
    const b = rgba[i + 2];
    const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    sum += luma;
    sampled += 1;
    if (luma > brightPixelLuma) {
      bright += 1;
    }
    if (luma > max) {
      max = luma;
    }
    if (isPatchPixel(r, g, b, thresholds)) {
      patch += 1;
    }
  }
  return {
    width: 0,
    height: 0,
    meanLuma: sampled === 0 ? 0 : sum / sampled,
    maxLuma: max,
    brightFraction: sampled === 0 ? 0 : bright / sampled,
    patchFraction: sampled === 0 ? 0 : patch / sampled,
    sampled,
  };
}

/**
 * Whether the patch covers at least the minimum fraction of the sampled frame.
 * @param {FrameStats} stats
 * @param {Thresholds} thresholds
 * @return {boolean}
 */
export function hasPatch(stats, thresholds) {
  return stats.patchFraction >= thresholds.minPatchFraction;
}

/**
 * Whether the sampled frame meets both the picture and patch thresholds.
 * @param {FrameStats} stats
 * @param {Thresholds} thresholds
 * @return {boolean}
 */
export function isVerifiedPicture(stats, thresholds) {
  return isPicture(stats, thresholds) && hasPatch(stats, thresholds);
}

/**
 * Classify one reading against the previous decoded-frame count.
 *
 * `advancing` needs the counter to MOVE between two readings and to have been
 * non-zero before: a single decoded frame that then freezes satisfies
 * `totalVideoFrames > 0`, and a frozen frame is the false green Tier B exists
 * to eliminate.
 *
 * Advancing is not enough on its own (#126). A session can deliver advancing
 * BLACK frames and then die: run 46061434067 accepted such a session, it hit
 * `SERVER_DISCONNECTED`, the viewer's in-page reconnect got `NVST_R_BUSY`
 * from the producer, and the spec spent its whole 120 s picture poll sampling
 * 0x0 frames from a dead session instead of opening a new one. So a session
 * is usable only once an advancing reading is also a picture; advancing black
 * frames send the warm-up on to the next session like no frames do.
 *
 * This cannot pass a viewer that shows no picture: a producer or viewer that
 * is black on every session exhausts the attempts and fails the gate.
 *
 * The 'usable' verdict uses `isPicture` (luma only, like the poll). The spec applies
 * `isVerifiedPicture` at the final assertion, so a session showing a picture without
 * the patch proceeds without a reload and fails at that assertion.
 *
 * @param {number | null} previousFrames  null on a session's first reading
 * @param {Observation} observation
 * @param {Thresholds} thresholds
 * @return {'usable' | 'advancing-black' | 'not-advancing'}
 */
export function classifyReading(previousFrames, observation, thresholds) {
  const advancing =
    previousFrames !== null && previousFrames > 0 && observation.frames > previousFrames;
  if (!advancing) {
    return 'not-advancing';
  }
  return isPicture(observation.stats, thresholds) ? 'usable' : 'advancing-black';
}

/**
 * Open sessions until one is usable, or give up.
 *
 * @param {object} options
 * @param {number} options.maxAttempts  sessions to try before failing
 * @param {number} options.attemptWindowMs  how long one session may take
 * @param {Thresholds} options.thresholds
 * @param {(attempt: number) => Promise<void>} options.openSession  starts a
 *     NEW session (the spec reloads the page)
 * @param {() => Promise<Observation>} options.observe  waits one sampling
 *     interval, then reads the page
 * @param {() => number} [options.now]  clock, in ms
 * @param {(line: string) => void} [options.log]
 * @return {Promise<{attempt: number, stats: FrameStats} | null>}  the usable
 *     session, or null when none was
 */
export async function warmUpSession({
  maxAttempts,
  attemptWindowMs,
  thresholds,
  openSession,
  observe,
  now = Date.now,
  log = () => {},
}) {
  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    await openSession(attempt);
    const deadline = now() + attemptWindowMs;
    let previousFrames = null;
    let sawAdvancingBlack = false;
    while (now() < deadline) {
      const observation = await observe();
      const verdict = classifyReading(previousFrames, observation, thresholds);
      if (verdict === 'usable') {
        log(`session attempt ${attempt}/${maxAttempts}: frames advancing with a picture`);
        return { attempt, stats: observation.stats };
      }
      if (verdict === 'advancing-black') {
        sawAdvancingBlack = true;
      }
      previousFrames = observation.frames;
    }
    log(
      `session attempt ${attempt}/${maxAttempts}: ` +
        (sawAdvancingBlack
          ? 'frames advancing but every sample black, reloading'
          : 'no advancing frames, reloading'),
    );
  }
  return null;
}

/**
 * Builds the attestation document the spec writes and
 * script/ci/verify_tier_b_attestation.py re-checks (owv#242). Pure: the
 * environment is injected so a hosted test can run it without a GPU.
 *
 * @param {{width: number, height: number, meanLuma: number, maxLuma: number,
 *     brightFraction: number, patchFraction: number}} stats Reduced frame.
 * @param {Record<string, string | undefined>} env Environment, normally
 *     process.env; supplies GITHUB_SHA and GITHUB_RUN_ID.
 * @return {object} The attestation document.
 */
export function buildAttestation(stats, env) {
  return {
    commit: env.GITHUB_SHA ?? '',
    run_id: env.GITHUB_RUN_ID ?? '',
    width: stats.width,
    height: stats.height,
    meanLuma: stats.meanLuma,
    maxLuma: stats.maxLuma,
    brightFraction: stats.brightFraction,
    patchFraction: stats.patchFraction,
  };
}
