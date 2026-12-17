import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {
  CONNECT_ESCALATION_MS,
  FRAME_STALL_POLL_MS,
  FRAME_STALL_SAMPLES,
  TERMINAL_ESCALATION_MS,
  createStatusController,
} from '/tierb/apps/stream-only/src/streamStatus.js';
import {buildStreamConfig} from '/tierb/packages/stream-core/src/buildStreamConfig.js';

const [mode, file] = process.argv.slice(2);
const locales = new Map([
  ['README.md', {
    seconds: '(?:seconds|s)\\b',
    minutes: 'minutes\\b',
    library: /\blibrary\b/i,
    fallback: /\b(?:fallback|cap|at most|ceiling|backstop)\b/i,
    attempts: /attempt|retr/i,
    frames: /frame/i,
    reconnectDenial: /nothing is reconnecting/i,
  }],
  ['README.zh-TW.md', {
    seconds: '秒',
    minutes: '分鐘',
    library: /函式庫/,
    fallback: /上限|最長|最长|保底|最多/,
    attempts: /次|嘗試/,
    frames: /畫面|画面|幀|帧/,
    reconnectDenial: /沒有任何重新連線|不會自動重連|不會重新連線/,
  }],
  ['README.zh-CN.md', {
    seconds: '秒',
    minutes: '分钟',
    library: /库/,
    fallback: /上限|最長|最长|保底|最多/,
    attempts: /次|尝试/,
    frames: /畫面|画面|幀|帧/,
    reconnectDenial: /没有任何重新连接|不会自动重连|不会重新连接/,
  }],
  ['README.ja.md', {
    seconds: '秒',
    minutes: '分',
    library: /ライブラリ/,
    fallback: /上限|最大|フォールバック|最長/,
    attempts: /回|試行/,
    frames: /フレーム|映像/,
    reconnectDenial: /再接続(?:は)?(?:行|し)ません|再接続していません/,
  }],
]);

const locale = locales.get(file);
if (!['startup', 'loss'].includes(mode) || !locale) {
  console.error('Usage: node readme_troubleshooting.mjs <startup|loss> <README basename>');
  process.exit(2);
}

const anchor = 'connecting to <server>:<port>...';
const sentenceBoundary = /\.\s+|[。；;]/;
const section = readFileSync(0, 'utf8');
const bullets = section
    .split(/\r?\n[ \t]*\r?\n|\r?\n(?=[ \t]*(?:[-+*][ \t]+|#{1,6}[ \t]+))/)
    .map((block) => block.trim().replace(/\s+/g, ' '))
    .filter((block) => /^[-+*] /.test(block));

function fail(expected, excerpt) {
  console.error(`${file}: ${mode} bullet: ${expected} -- ${excerpt.slice(0, 240)}`);
  process.exitCode = 1;
}

function findBullet(text) {
  const matches = bullets.filter((bullet) => bullet.includes(text));
  if (matches.length !== 1) {
    fail(`expected one list item containing "${text}", found ${matches.length}`,
        (matches.join(' | ') || section).replace(/\s+/g, ' ').trim());
    return;
  }
  return matches[0];
}

if (mode === 'startup') {
  const bullet = findBullet(anchor);
  if (bullet) {
    checkStartup(bullet);
  }
} else {
  checkLoss();
}

function localizedDuration(seconds) {
  const duration = [`${seconds} ${locale.seconds}`];
  if (Number.isInteger(seconds / 60)) {
    duration.push(`${seconds / 60} ${locale.minutes}`);
  }
  return new RegExp(`(?<![\\d.])(?:${duration.join('|')})`, 'i');
}

function checkStartup(bullet) {
  const status = {
    textContent: '',
    classList: {toggle() {}, add() {}, remove() {}},
  };
  const logger = {info() {}, error() {}, warn() {}, debug() {}};
  let callback;
  let delay;
  const controller = createStatusController(status, null, logger, {
    setTimer(onTimeout, timeout) {
      callback = onTimeout;
      delay = timeout;
      return 1;
    },
    clearTimer() {},
  });
  controller.connecting(anchor);
  assert.equal(delay, CONNECT_ESCALATION_MS);
  callback();

  for (const text of [status.textContent, 'SIGNALING_SERVER', 'livestream.ports.signal']) {
    if (!bullet.includes(text)) {
      fail(`expected "${text}"`, bullet);
    }
  }

  const seconds = CONNECT_ESCALATION_MS / 1000;
  const quantity = localizedDuration(seconds);
  const timingSentences = bullet.split(sentenceBoundary)
      .filter((sentence) => quantity.test(sentence));
  if (timingSentences.length === 0) {
    fail(`expected a localized duration of ${seconds} seconds`,
        bullet.slice(bullet.indexOf(anchor)));
  } else if (!timingSentences.some((sentence) =>
    locale.library.test(sentence) && locale.fallback.test(sentence))) {
    fail('expected the duration, streaming library and fallback cap in one sentence',
        timingSentences.join(' | '));
  }

  for (const stale of [
    /about 20 seconds\b|(?<!\d)20 秒/i,
    /keeps retrying session start in the background/i,
  ]) {
    const match = bullet.match(stale);
    if (match) {
      fail(`remove stale claim "${match[0]}"`, bullet.slice(Math.max(0, match.index - 40)));
    }
  }
}

function checkLoss() {
  const status = {
    textContent: '',
    classList: {toggle() {}, add() {}, remove() {}},
  };
  const logger = {info() {}, error() {}, warn() {}, debug() {}};
  let callback;
  let delay;
  const controller = createStatusController(status, null, logger, {
    setTimer(onTimeout, timeout) {
      callback = onTimeout;
      delay = timeout;
      return 1;
    },
    clearTimer() {},
  });
  controller.stopped();
  const reconnectText = status.textContent;
  if (delay !== TERMINAL_ESCALATION_MS || typeof callback !== 'function') {
    fail(`expected a terminal timer of ${TERMINAL_ESCALATION_MS} ms`, `timer delay: ${delay}`);
    return;
  }
  callback();

  const bullet = findBullet(status.textContent.split('.')[0]);
  if (!bullet) {
    return;
  }
  if (!bullet.includes(reconnectText)) {
    fail(`expected "${reconnectText}"`, bullet);
  }

  const sentences = bullet.replace(/`[^`]*`/g, ' ').split(sentenceBoundary);
  const terminalSeconds = TERMINAL_ESCALATION_MS / 1000;
  const terminalDuration = localizedDuration(terminalSeconds);
  if (!sentences.some((sentence) => terminalDuration.test(sentence) &&
      locale.library.test(sentence) && locale.fallback.test(sentence))) {
    fail(`expected the localized ${terminalSeconds}-second duration, streaming library and fallback cap in one sentence`, bullet);
  }

  const budget = buildStreamConfig('127.0.0.1', 49100).maxReconnects;
  const budgetQuantity = new RegExp(`(?<![\\d.])${budget}(?!\\d|\\.\\d)`);
  const budgetSentences = sentences.flatMap((sentence, index) =>
    budgetQuantity.test(sentence) && locale.attempts.test(sentence) &&
    locale.library.test(sentence) ? [index] : []);
  if (budgetSentences.length === 0) {
    fail(`expected ${budget} attempts or retries and the streaming library in one sentence`, bullet);
  }

  const stallSeconds = FRAME_STALL_POLL_MS * FRAME_STALL_SAMPLES / 1000;
  const stallDuration = localizedDuration(stallSeconds);
  if (!sentences.some((sentence, index) => stallDuration.test(sentence) &&
      locale.frames.test(sentence) && (budgetSentences.length === 0 ||
        budgetSentences.some((budgetIndex) => budgetIndex !== index)))) {
    fail(`expected the localized ${stallSeconds}-second frame stall duration in a sentence separate from the reconnect budget`, bullet);
  }

  for (const stale of [
    /waiting for frames to resume/,
    /about 15 seconds|(?<!\d)15 秒/i,
    new RegExp(`nothing is reconnecting|${locale.reconnectDenial.source}`, 'i'),
  ]) {
    const match = bullet.match(stale);
    if (match) {
      fail(`remove stale claim "${match[0]}"`, bullet.slice(Math.max(0, match.index - 40)));
    }
  }
}
