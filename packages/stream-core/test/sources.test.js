// Loads every module under src/ (#85).
//   node --test
// Node's test coverage counts only the files a test process actually loads, and
// `--test-coverage-include` filters THAT set -- it does not add files nobody
// imported. So a new src/ file that is neither re-exported by the barrel nor
// imported by a test would be missing from the denominator instead of counting
// at 0%, and the 90% gate would never see it. Importing every file here puts
// each one in: an untested module then shows up with its function bodies
// uncovered and pulls the number down, the way `source = /ci` does for Python.
//
// The list is read off the directory, not written down, so a file added later
// is picked up without anyone remembering to touch this test.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SRC_DIR = fileURLToPath(new URL('../src/', import.meta.url));

function listSources(dir) {
  const found = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) {
      found.push(...listSources(full));
    } else if (/\.[cm]?js$/.test(entry.name)) {
      found.push(full);
    }
  }
  return found.sort();
}

test('every module under src/ is loaded, so each one is in the denominator', async () => {
  const files = listSources(SRC_DIR);
  // The package entry must be among them, or the walk looked in the wrong place
  // and the loop below would prove nothing.
  assert.ok(
    files.includes(join(SRC_DIR, 'index.js')),
    `src/index.js not found under ${SRC_DIR}: ${JSON.stringify(files)}`,
  );
  for (const file of files) {
    const mod = await import(pathToFileURL(file).href);
    assert.equal(typeof mod, 'object', `${file} did not load as a module`);
  }
});
