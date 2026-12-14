import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import playwrightCommon from 'playwright/lib/common';

const e2eDir = fileURLToPath(new URL('.', import.meta.url));
const configPath = fileURLToPath(new URL('playwright.config.ts', import.meta.url));
const { config } = await playwrightCommon.configLoader.loadConfigFromFile(
    configPath);

const expectedSwitches = [
  '--disable-features=WebRtcHideLocalIpsWithMdns',
  '--autoplay-policy=no-user-gesture-required',
];

function hasTierBTest(suite, projectName) {
  return suite.specs.some((spec) =>
    spec.file === 'tier-b-visual.spec.ts' &&
    spec.tests.some((listedTest) => listedTest.projectName === projectName),
  ) || (suite.suites ?? []).some((child) => hasTierBTest(child, projectName));
}

for (const [name, headless] of [
  ['chromium-tier-b', true],
  ['chromium-tier-b-headed', false],
]) {
  test(`${name} uses the expected browser settings and lists Tier B tests`, () => {
    const project = config.projects.find((candidate) => candidate.name === name);
    assert.ok(project, `Missing Playwright project ${name}`);
    assert.equal(project.use.headless, headless);

    const args = project.use.launchOptions?.args ?? [];
    if (headless) {
      assert.deepEqual(args, expectedSwitches);
    } else {
      for (const expectedSwitch of expectedSwitches) {
        assert.ok(args.includes(expectedSwitch), `Missing ${expectedSwitch}`);
      }
    }

    const result = spawnSync('npx', [
      'playwright', 'test', '--list', '--reporter=json', `--project=${name}`,
    ], { cwd: e2eDir, encoding: 'utf8' });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr + result.stdout);

    const report = JSON.parse(result.stdout);
    assert.ok(
        report.suites.some((suite) => hasTierBTest(suite, name)),
        `${name} did not list any tests from tier-b-visual.spec.ts`);
  });
}

test('chromium-tier-b-headed sizes its window to the Xvfb screen', () => {
  const loadArgs = (env) => {
    const result = spawnSync('node', ['--input-type=module', '-e', `
      import playwrightCommon from 'playwright/lib/common';

      const { config } = await playwrightCommon.configLoader.loadConfigFromFile(
          process.argv[1]);
      const project = config.projects.find(
          (candidate) => candidate.name === 'chromium-tier-b-headed');
      console.log(JSON.stringify(project.use.launchOptions.args));
    `, configPath], { cwd: e2eDir, encoding: 'utf8', env });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr + result.stdout);
    return JSON.parse(result.stdout);
  };

  const customArgs = loadArgs({ ...process.env, OWV_XVFB_SCREEN: '1024x768' });
  const defaultEnv = { ...process.env };
  delete defaultEnv.OWV_XVFB_SCREEN;
  const defaultArgs = loadArgs(defaultEnv);

  assert.deepEqual(
      customArgs.filter((arg) => arg.startsWith('--window-size=')),
      ['--window-size=1024,768']);
  assert.deepEqual(
      defaultArgs.filter((arg) => arg.startsWith('--window-size=')),
      ['--window-size=1280,720']);

  for (const args of [customArgs, defaultArgs]) {
    assert.deepEqual(
        args.filter((arg) => arg.startsWith('--window-position=')),
        ['--window-position=0,0']);
    assert.ok(!args.some((arg) => arg === '--disable-dev-shm-usage' ||
      arg.startsWith('--disable-dev-shm-usage=')));
  }
});
