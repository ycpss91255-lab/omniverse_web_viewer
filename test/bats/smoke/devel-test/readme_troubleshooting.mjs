import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {
  CONNECT_ESCALATION_MS,
  createStatusController,
} from '/tierb/apps/stream-only/src/streamStatus.js';

const [mode, file] = process.argv.slice(2);
const locales = new Map([
  ['README.md', {
    seconds: '(?:seconds|s)\\b',
    minutes: 'minutes\\b',
    library: /\blibrary\b/i,
    fallback: /\b(?:fallback|cap|at most|ceiling|backstop)\b/i,
  }],
  ['README.zh-TW.md', {
    seconds: '秒',
    minutes: '分鐘',
    library: /函式庫/,
    fallback: /上限|最長|最长|保底|最多/,
  }],
  ['README.zh-CN.md', {
    seconds: '秒',
    minutes: '分钟',
    library: /库/,
    fallback: /上限|最長|最长|保底|最多/,
  }],
  ['README.ja.md', {
    seconds: '秒',
    minutes: '分',
    library: /ライブラリ/,
    fallback: /上限|最大|フォールバック|最長/,
  }],
]);

const locale = locales.get(file);
if (mode !== 'startup' || !locale) {
  console.error('Usage: node readme_troubleshooting.mjs startup <README basename>');
  process.exit(2);
}

const anchor = 'connecting to <server>:<port>...';
const section = readFileSync(0, 'utf8');
const bullets = section
    .split(/\r?\n[ \t]*\r?\n|\r?\n(?=[ \t]*(?:[-+*][ \t]+|#{1,6}[ \t]+))/)
    .map((block) => block.trim().replace(/\s+/g, ' '))
    .filter((block) => /^[-+*] /.test(block) && block.includes(anchor));

function fail(expected, excerpt) {
  console.error(`${file}: startup bullet: ${expected} -- ${excerpt.slice(0, 240)}`);
  process.exitCode = 1;
}

if (bullets.length !== 1) {
  fail(`expected one list item containing "${anchor}", found ${bullets.length}`,
      (bullets.join(' | ') || section).replace(/\s+/g, ' ').trim());
} else {
  checkStartup(bullets[0]);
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
  const duration = [`${seconds} ${locale.seconds}`];
  if (Number.isInteger(seconds / 60)) {
    duration.push(`${seconds / 60} ${locale.minutes}`);
  }
  const quantity = new RegExp(`(?<![\\d.])(?:${duration.join('|')})`, 'i');
  const timingSentences = bullet.split(/\.\s+|[。；;]/)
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
