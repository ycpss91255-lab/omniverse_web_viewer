function isInboundVideo([, report]) {
  return report.type === 'inbound-rtp' && (report.kind ?? report.mediaType) === 'video';
}

export function judgeInboundVideo(before, after, thresholds) {
  const beforeVideo = before.find(isInboundVideo);
  const afterVideo = after.find(isInboundVideo);

  if (!beforeVideo || !afterVideo) {
    return {
      ok: false,
      framesDecodedDelta: null,
      freezeCountDelta: null,
      failures: ['Missing inbound video report'],
    };
  }

  if (beforeVideo[0] !== afterVideo[0]) {
    return {
      ok: false,
      framesDecodedDelta: null,
      freezeCountDelta: null,
      failures: ['Inbound video report IDs differ'],
    };
  }

  const framesDecodedDelta = afterVideo[1].framesDecoded - beforeVideo[1].framesDecoded;
  const beforeFreezeCount = beforeVideo[1].freezeCount;
  const afterFreezeCount = afterVideo[1].freezeCount;
  const freezeCountDelta = Number.isFinite(beforeFreezeCount) && Number.isFinite(afterFreezeCount)
    ? afterFreezeCount - beforeFreezeCount
    : null;

  const failures = [];
  if (!(framesDecodedDelta >= thresholds.minFramesDecodedDelta)) {
    failures.push('framesDecoded did not increase');
  }
  if (freezeCountDelta !== null && freezeCountDelta > thresholds.maxFreezeCountDelta) {
    failures.push('freezeCount increased');
  }
  return { ok: failures.length === 0, framesDecodedDelta, freezeCountDelta, failures };
}

export async function runStatsWindow({ sample, wait, writeEvidence, thresholds }) {
  const before = await sample();
  await wait(thresholds.webrtcStatsWindowMs);
  const after = await sample();
  const verdict = judgeInboundVideo(before, after, thresholds);
  await writeEvidence({ before, after, verdict });
  return verdict;
}
