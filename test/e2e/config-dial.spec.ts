// Tier-1 browser config-dial e2e.
//
// Goal: prove that the bundle ACTUALLY SERVED by the runtime image (after the
// entrypoint renders the sentinel templates) feeds the injected
// SIGNALING_SERVER:SIGNALING_PORT (and, for stream-only, the media port) into
// the streaming client at the browser layer. The bats specs prove the
// entrypoint `sed` is correct; this proves the rendered bundle uses those
// values once a real Chromium boots it. No GPU / Isaac / Kit needed -- the app
// dials a dead test host and we record what it dials.
//
// We DO NOT import anything from @nvidia. Instead we wrap window.WebSocket and
// window.RTCPeerConnection (via addInitScript, before app code runs) to capture
// the constructor arguments the streaming library passes, while still building
// the real objects so the app's normal (failing) connect path proceeds.
//
// Single app (stream-only). Asserts the `owv:dial`
// CustomEvent main.ts dispatches (the stable, primary signal) plus a
// best-effort WebSocket-URL check.

import { test, expect, type Page } from '@playwright/test';

interface DialRecord {
  ws: string[];
  pc: unknown[];
}

interface DialEvent {
  server: unknown;
  port: unknown;
  mediaPort: unknown;
}

declare global {
  interface Window {
    __OWV_DIALS__: DialRecord;
    __OWV_DIAL_EVENT__: DialEvent | null;
  }
}

const BASE_URL = process.env.OWV_BASE_URL || 'http://127.0.0.1:5174';
const SIGNALING_CASES: Partial<Record<string, string>> = JSON.parse(
  process.env.OWV_SIGNALING_CASES ?? '{}',
);
const EXPECT_SERVER = process.env.OWV_EXPECT_SERVER || '';
const EXPECT_PORT = process.env.OWV_EXPECT_PORT || '';
const EXPECT_MEDIA = process.env.OWV_EXPECT_MEDIA; // optional

// Installed BEFORE any app script runs. Records dial targets without blocking
// the real connection attempt (which fails async against the dead test host --
// that is expected). Also captures the owv:dial CustomEvent for stream-only.
async function installDialRecorders(page: Page): Promise<void> {
  await page.addInitScript(() => {
    window.__OWV_DIALS__ = { ws: [], pc: [] };
    window.__OWV_DIAL_EVENT__ = null;

    const RealWebSocket = window.WebSocket;
    // Preserve the real prototype/statics (incl. CONNECTING/OPEN/CLOSING/CLOSED,
    // which the library may read) so it still gets a usable WS.
    const WrappedWebSocket = function (
      this: unknown,
      url: string | URL,
      protocols?: string | string[],
    ) {
      try {
        window.__OWV_DIALS__.ws.push(String(url));
      } catch {
        /* recording must never break the app */
      }
      return new RealWebSocket(url, protocols);
    } as unknown as typeof WebSocket;
    WrappedWebSocket.prototype = RealWebSocket.prototype;
    // Copy the readonly static numeric constants (CONNECTING/OPEN/CLOSING/CLOSED
    // and any others) without tripping TS's read-only check on named props.
    for (const key of Object.getOwnPropertyNames(RealWebSocket)) {
      if (key === 'prototype' || key === 'length' || key === 'name') {
        continue;
      }
      try {
        Object.defineProperty(
          WrappedWebSocket,
          key,
          Object.getOwnPropertyDescriptor(RealWebSocket, key) as PropertyDescriptor,
        );
      } catch {
        /* skip non-redefinable statics */
      }
    }
    window.WebSocket = WrappedWebSocket;

    if (typeof window.RTCPeerConnection !== 'undefined') {
      const RealRTC = window.RTCPeerConnection;
      const WrappedRTC = function (this: unknown, config?: RTCConfiguration) {
        try {
          window.__OWV_DIALS__.pc.push(config ?? null);
        } catch {
          /* recording must never break the app */
        }
        return new RealRTC(config);
      } as unknown as typeof RTCPeerConnection;
      WrappedRTC.prototype = RealRTC.prototype;
      window.RTCPeerConnection = WrappedRTC;
    }

    document.addEventListener('owv:dial', (e: Event) => {
      const detail = (e as CustomEvent).detail as DialEvent;
      window.__OWV_DIAL_EVENT__ = {
        server: detail?.server,
        port: detail?.port,
        mediaPort: detail?.mediaPort,
      };
    });
  });
}

test.beforeEach(() => {
  expect(EXPECT_SERVER, 'OWV_EXPECT_SERVER must be set').not.toBe('');
  expect(EXPECT_PORT, 'OWV_EXPECT_PORT must be set').not.toBe('');
});

test('stream-only dials the injected target', async ({ page }) => {
  const pageErrors: string[] = [];
  page.on('pageerror', (err) => pageErrors.push(String(err)));

  await installDialRecorders(page);
  await page.goto(BASE_URL, { waitUntil: 'domcontentloaded' });

  // PRIMARY assertion: the owv:dial CustomEvent (stable, emitted by OUR app).
  await expect
    .poll(() => page.evaluate(() => window.__OWV_DIAL_EVENT__), {
      message: 'owv:dial event was never dispatched',
      timeout: 15_000,
    })
    .not.toBeNull();

  const dial = await page.evaluate(() => window.__OWV_DIAL_EVENT__);
  expect(dial, 'owv:dial detail').not.toBeNull();
  expect(String(dial?.server)).toBe(EXPECT_SERVER);
  expect(String(dial?.server)).toBe('203.0.113.7');
  expect(String(dial?.port)).toBe(EXPECT_PORT);
  if (EXPECT_MEDIA === undefined || EXPECT_MEDIA === '') {
    // D1: unset MEDIA_PORT renders to null -> mediaPort omitted/null.
    expect(dial?.mediaPort == null).toBe(true);
  } else {
    expect(dial?.mediaPort).toBe(Number(EXPECT_MEDIA));
  }

  // BONUS (best-effort): the streaming library should open a signaling WS to
  // the same server. The lib may dial differently (or not synchronously); log
  // and tolerate -- the event above is the contract, the WS is corroboration.
  const wsUrls = await page.evaluate(() => window.__OWV_DIALS__.ws);
  if (wsUrls.length > 0) {
    const hit = wsUrls.some((u) => u.includes(EXPECT_SERVER));
    if (!hit) {
      // eslint-disable-next-line no-console
      console.log(`[e2e] WS bonus: no WS URL contained ${EXPECT_SERVER}: ${JSON.stringify(wsUrls)}`);
    }
  } else {
    // eslint-disable-next-line no-console
    console.log('[e2e] WS bonus: library opened no WebSocket synchronously (tolerated)');
  }

  // The app must NOT have surfaced a config error (a dead-host connection
  // failure is fine; an invalid/unsubstituted config is not).
  const status = page.locator('#stream-status');
  await expect(status).not.toHaveClass(/error/);
  await expect(status).not.toContainText(/invalid/i);

  // The collector above was registered and then never read, so an uncaught
  // exception in OUR OWN bundle passed this gate silently -- although
  // asserting it is the point of this gate. The dial event
  // is dispatched BEFORE the streaming library is wired, so main.ts could throw
  // while wiring the status callbacks and the primary assertion above would
  // still pass, with #stream-status neither in `error` nor reading `invalid`.
  // Dying against the dead test host is expected and is not an uncaught error:
  // the connect rejection is caught in main.ts.
  expect(pageErrors, `uncaught page errors: ${pageErrors.join(' | ')}`).toEqual([]);
});

async function expectSignalingConstructor(page: Page, caseName: string, expectedUrl: string): Promise<void> {
  const pageUrl = SIGNALING_CASES[caseName] ?? '';
  expect(pageUrl, `OWV_SIGNALING_CASES must include ${caseName}`).not.toBe('');

  await installDialRecorders(page);
  await page.goto(pageUrl, { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(
    () => window.__OWV_DIALS__.ws.some((u) => u.includes('/sign_in')),
    undefined,
    { timeout: 15_000 },
  );

  const signIn = (await page.evaluate(() => window.__OWV_DIALS__.ws))
    .filter((u) => u.includes('/sign_in'))
    .map((u) => u.split('?')[0]);
  expect(signIn.length).toBeGreaterThan(0);
  expect(new Set(signIn)).toEqual(new Set([expectedUrl]));
}

test('signaling constructor localhost ws', async ({ page }) => {
  await expectSignalingConstructor(page, 'localhost-ws', 'ws://localhost:49177/sign_in');
});

test('signaling constructor localhost wss', async ({ page }) => {
  await expectSignalingConstructor(page, 'localhost-wss', 'wss://localhost:49177/sign_in');
});

test('signaling constructor IPv4 ws', async ({ page }) => {
  await expectSignalingConstructor(page, 'ipv4-ws', 'ws://203.0.113.7:49177/sign_in');
});

test('signaling constructor IPv4 wss', async ({ page }) => {
  await expectSignalingConstructor(page, 'ipv4-wss', 'wss://203.0.113.7:49177/sign_in');
});

test('signaling constructor hostname wss', async ({ page }) => {
  await expectSignalingConstructor(page, 'hostname-wss', 'wss://kit.example.test:49177/sign_in');
});
