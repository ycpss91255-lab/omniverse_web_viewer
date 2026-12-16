export function parseXvfbScreen(value) {
  if (value === undefined || value === '') {
    return {width: 1280, height: 720};
  }

  const match = typeof value === 'string' && /^([1-9]\d*)x([1-9]\d*)$/.exec(value);
  if (!match) {
    throw new Error('OWV_XVFB_SCREEN must use WIDTHxHEIGHT with positive integers');
  }

  const [, width, height] = match;
  return {width: Number(width), height: Number(height)};
}
