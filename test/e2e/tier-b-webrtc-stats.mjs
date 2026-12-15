function isInboundVideo([, report]) {
  return report.type === 'inbound-rtp' && (report.kind ?? report.mediaType) === 'video';
}

function pairInboundVideo(before, after) {
  const beforeVideos = new Map(before.filter(isInboundVideo));
  const afterVideos = new Map(after.filter(isInboundVideo));

  if (!beforeVideos.size || !afterVideos.size) {
    return { failure: 'Missing inbound video report' };
  }

  const commonIds = [...beforeVideos.keys()].filter(id => afterVideos.has(id));
  if (commonIds.length !== 1) {
    return { failure: commonIds.length ? 'Ambiguous inbound video reports' : 'Inbound video report IDs differ' };
  }

  const [id] = commonIds;
  return { beforeVideo: beforeVideos.get(id), afterVideo: afterVideos.get(id) };
}

export function judgeInboundVideo(before, after, thresholds) {
  return judgeVideoPair(pairInboundVideo(before, after), thresholds);
}

function judgeVideoPair({ beforeVideo, afterVideo, failure }, thresholds) {
  if (failure) {
    return {
      ok: false,
      framesDecodedDelta: null,
      freezeCountDelta: null,
      failures: [failure],
      skips: [],
    };
  }

  const beforeFramesDecoded = beforeVideo.framesDecoded;
  const afterFramesDecoded = afterVideo.framesDecoded;
  const framesDecodedDelta = Number.isFinite(beforeFramesDecoded) && Number.isFinite(afterFramesDecoded)
    ? afterFramesDecoded - beforeFramesDecoded
    : null;
  const beforeFreezeCount = beforeVideo.freezeCount;
  const afterFreezeCount = afterVideo.freezeCount;
  const freezeCountDelta = Number.isFinite(beforeFreezeCount) && Number.isFinite(afterFreezeCount)
    ? afterFreezeCount - beforeFreezeCount
    : null;

  const failures = [];
  if (framesDecodedDelta === null || !(framesDecodedDelta >= thresholds.minFramesDecodedDelta)) {
    failures.push('framesDecoded did not increase');
  }
  if (freezeCountDelta !== null && freezeCountDelta > thresholds.maxFreezeCountDelta) {
    failures.push('freezeCount increased');
  } else if (freezeCountDelta !== null && freezeCountDelta < 0) {
    failures.push('freezeCount went backwards');
  }
  const skips = freezeCountDelta === null ? ['freezeCount unavailable, check skipped'] : [];
  return { ok: failures.length === 0, framesDecodedDelta, freezeCountDelta, failures, skips };
}

function finiteOrNull(value) {
  return Number.isFinite(value) ? value : null;
}

function counterDelta(before, after) {
  return before !== null && after !== null ? after - before : null;
}

function snapshotCounters({ framesDecoded, freezeCount, packetsLost, qpSum }) {
  return {
    framesDecoded: finiteOrNull(framesDecoded),
    freezeCount: finiteOrNull(freezeCount),
    packetsLost: finiteOrNull(packetsLost),
    qpSum: finiteOrNull(qpSum),
  };
}

function videoDiagnostics({ beforeVideo, afterVideo, failure }) {
  if (failure) return null;

  const before = snapshotCounters(beforeVideo);
  const after = snapshotCounters(afterVideo);
  const framesDecodedDelta = counterDelta(before.framesDecoded, after.framesDecoded);
  const packetsLostDelta = counterDelta(before.packetsLost, after.packetsLost);
  const qpSumDelta = counterDelta(before.qpSum, after.qpSum);
  const windowMeanQp = framesDecodedDelta > 0 && qpSumDelta !== null
    ? qpSumDelta / framesDecodedDelta
    : null;
  return { framesDecodedDelta, packetsLostDelta, qpSumDelta, windowMeanQp, before, after };
}

function validateThreshold(thresholds, key, minimum) {
  const value = thresholds?.[key];
  if (!Number.isInteger(value) || value < minimum) {
    throw new Error(`${key} must be an integer greater than or equal to ${minimum}`);
  }
}

export function statsWindowBudgetMs(thresholds) {
  return thresholds.webrtcStatsWindowMs + 30000;
}

export async function runStatsWindow({ sample, wait, writeEvidence, thresholds, log }) {
  validateThreshold(thresholds, 'webrtcStatsWindowMs', 1);
  validateThreshold(thresholds, 'minFramesDecodedDelta', 1);
  validateThreshold(thresholds, 'maxFreezeCountDelta', 0);
  let before = null;
  let after = null;
  try {
    before = await sample();
    await wait(thresholds.webrtcStatsWindowMs);
    after = await sample();
  } catch (error) {
    try {
      await writeEvidence({ before, after, error: error instanceof Error ? error.message : String(error) });
    } finally {
      throw error;
    }
  }
  const pair = pairInboundVideo(before, after);
  const verdict = judgeVideoPair(pair, thresholds);
  const diagnostics = videoDiagnostics(pair);
  await writeEvidence({ before, after, verdict, diagnostics });
  for (const message of verdict.skips) {
    log?.(message);
  }
  return verdict;
}
