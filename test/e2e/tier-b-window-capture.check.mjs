import { captureWindow } from './tier-b-window-capture.mjs';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { addAbortSignal } from 'node:stream';
import { test } from 'node:test';
import { chromium } from 'playwright';

test('captures the entire Xvfb screen containing headed Chromium', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'owv-window-capture-'));
  const outputPath = join(directory, 'screen.png');
  let browser;
  try {
    const xvfb = spawn('Xvfb', [
      '-displayfd', '3', '-nolisten', 'tcp', '-screen', '0', '1280x720x24',
    ], { stdio: ['ignore', 'ignore', 'inherit', 'pipe'] });
    const displayPipe = xvfb.stdio[3];
    xvfb.on('error', (error) => displayPipe.destroy(error));
    const closed = new Promise((resolve) => xvfb.once('close', resolve));
    try {
      addAbortSignal(AbortSignal.timeout(10_000), displayPipe);
      displayPipe.setEncoding('utf8');
      let displayLine = '';
      for await (const chunk of displayPipe) {
        displayLine += chunk;
        if (displayLine.includes('\n')) break;
      }
      const displayNumber = displayLine.trim();
      assert.match(displayNumber, /^\d+$/, 'Xvfb did not report a display number');
      const display = `:${displayNumber}`;

      browser = await chromium.launch({
        headless: false,
        args: ['--window-position=0,0', '--window-size=800,600'],
        env: { ...process.env, DISPLAY: display },
      });
      const context = await browser.newContext({ viewport: null });
      const page = await context.newPage();
      await page.setContent(`
        <body style="margin:0;background:white">
          <p id="stream-status">connecting</p>
          <div id="marker" style="position:absolute;left:100px;top:200px;
              width:40px;height:40px;background:#ff0000"></div>
        </body>
      `);
      const marker = await page.evaluate(async () => {
        await new Promise((resolve) => {
          requestAnimationFrame(() => requestAnimationFrame(resolve));
        });
        const { left, top, width, height } =
            document.querySelector('#marker').getBoundingClientRect();
        return {
          sideBorderWidth: window.outerWidth - window.innerWidth,
          x: window.screenX + left + width / 2,
          y: window.screenY + window.outerHeight - window.innerHeight +
              top + height / 2,
        };
      });
      assert.equal(marker.sideBorderWidth, 0);

      await captureWindow({ display, outputPath });

      const dimensions = execFileSync(
          'identify', ['-format', '%w %h', outputPath], { encoding: 'utf8' });
      assert.equal(dimensions, '1280 720');
      const pixel = (x, y) => execFileSync('convert', [
        outputPath, '-format', `%[hex:u.p{${x},${y}}]`, 'info:',
      ], { encoding: 'utf8' }).toUpperCase();
      const markerColor = pixel(marker.x, marker.y);
      assert.equal(markerColor, 'FF0000');
      assert.notEqual(pixel(1270, 710), markerColor);
    } finally {
      try {
        await browser?.close();
      } finally {
        xvfb.kill();
        await closed;
      }
    }
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
