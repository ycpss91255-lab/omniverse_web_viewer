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
      failures: ['Missing inbound video report'],
    };
  }

  if (beforeVideo[0] !== afterVideo[0]) {
    return { ok: false, framesDecodedDelta: null, failures: ['Inbound video report IDs differ'] };
  }

  const framesDecodedDelta = afterVideo[1].framesDecoded - beforeVideo[1].framesDecoded;
  const ok = framesDecodedDelta >= thresholds.minFramesDecodedDelta;
  return { ok, framesDecodedDelta, failures: ok ? [] : ['framesDecoded did not increase'] };
}

export async function runStatsWindow({ sample, wait, writeEvidence, thresholds }) {
  const before = await sample();
  await wait(thresholds.webrtcStatsWindowMs);
  const after = await sample();
  const verdict = judgeInboundVideo(before, after, thresholds);
  await writeEvidence({ before, after, verdict });
  return verdict;
}
