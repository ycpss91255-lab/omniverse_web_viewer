function isInboundVideo([, report]) {
  return report.type === 'inbound-rtp' && (report.kind ?? report.mediaType) === 'video';
}

export function judgeInboundVideo(before, after, thresholds) {
  const beforeVideos = new Map(before.filter(isInboundVideo));
  const afterVideos = new Map(after.filter(isInboundVideo));

  if (!beforeVideos.size || !afterVideos.size) {
    return {
      ok: false,
      framesDecodedDelta: null,
      freezeCountDelta: null,
      failures: ['Missing inbound video report'],
      skips: [],
    };
  }

  const commonIds = [...beforeVideos.keys()].filter(id => afterVideos.has(id));
  if (commonIds.length !== 1) {
    return {
      ok: false,
      framesDecodedDelta: null,
      freezeCountDelta: null,
      failures: [commonIds.length ? 'Ambiguous inbound video reports' : 'Inbound video report IDs differ'],
      skips: [],
    };
  }

  const [id] = commonIds;
  const beforeVideo = beforeVideos.get(id);
  const afterVideo = afterVideos.get(id);
  const framesDecodedDelta = afterVideo.framesDecoded - beforeVideo.framesDecoded;
  const beforeFreezeCount = beforeVideo.freezeCount;
  const afterFreezeCount = afterVideo.freezeCount;
  const freezeCountDelta = Number.isFinite(beforeFreezeCount) && Number.isFinite(afterFreezeCount)
    ? afterFreezeCount - beforeFreezeCount
    : null;

  const failures = [];
  if (!(framesDecodedDelta >= thresholds.minFramesDecodedDelta)) {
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

export async function runStatsWindow({ sample, wait, writeEvidence, thresholds }) {
  const before = await sample();
  await wait(thresholds.webrtcStatsWindowMs);
  const after = await sample();
  const verdict = judgeInboundVideo(before, after, thresholds);
  await writeEvidence({ before, after, verdict });
  return verdict;
}
