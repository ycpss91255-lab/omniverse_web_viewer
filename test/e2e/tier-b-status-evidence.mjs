import {mkdir, readFile, rm, writeFile} from 'node:fs/promises';
import {join} from 'node:path';

const PNG_SIGNATURE = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

export async function captureStatusEvidence({page, capture, display, artifactDir, screen}) {
  await mkdir(artifactDir, {recursive: true});
  const pngPath = join(artifactDir, 'headed-tier-b-window-status.png');
  const jsonPath = join(artifactDir, 'headed-tier-b-window-status.json');
  try {
    await capture({display, outputPath: pngPath});
  } catch (error) {
    await rm(pngPath, {force: true});
    const evidence = {
      mode: 'headed',
      statusCaptured: false,
      statusText: '',
      width: null,
      height: null,
      screenMatches: false,
      captureError: error.message,
    };
    await writeFile(jsonPath, JSON.stringify(evidence, null, 2));
    return evidence;
  }

  const status = page.locator('#stream-status');
  const visible = await status.isVisible();
  const statusText = (await status.textContent({timeout: 1000}).catch((error) => {
    if (error.name === 'TimeoutError') return null;
    throw error;
  })) ?? '';

  const png = await readFile(pngPath);
  if (png.length < 33 || !png.subarray(0, 8).equals(PNG_SIGNATURE) ||
      png.readUInt32BE(8) !== 13 || png.toString('latin1', 12, 16) !== 'IHDR') {
    throw new Error('Invalid PNG header');
  }
  const width = png.readUInt32BE(16);
  const height = png.readUInt32BE(20);
  const evidence = {
    mode: 'headed',
    statusCaptured: visible && statusText.trim() !== '',
    statusText,
    width,
    height,
    screenMatches: width === screen.width && height === screen.height,
  };
  await writeFile(jsonPath, JSON.stringify(evidence, null, 2));
  return evidence;
}
