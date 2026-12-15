import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readdirSync, readFileSync } from 'node:fs';
import { get } from 'node:http';
import { createRequire } from 'node:module';
import { extname, join } from 'node:path';
import { after, test } from 'node:test';
import { createStaticServer } from '../script/static-server.mjs';

const DIST_ROOT = '/app/stream-only/dist';

async function startServer(cleanup) {
  const server = createStaticServer(DIST_ROOT);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  cleanup(() => new Promise((resolve, reject) => {
    server.close((error) => {
      if (error) reject(error);
      else resolve();
    });
  }));
  return server;
}

async function fetchFile(server, urlPath) {
  const response = await new Promise((resolve, reject) => {
    get(`http://127.0.0.1:${server.address().port}${urlPath}`, resolve).on('error', reject);
  });
  const chunks = [];
  for await (const chunk of response) {
    chunks.push(chunk);
  }
  return { response, body: Buffer.concat(chunks) };
}

test('root serves index', async () => {
  const server = await startServer(after);
  const { response, body } = await fetchFile(server, '/');

  assert.equal(response.statusCode, 200);
  assert.deepEqual(body, readFileSync(join(DIST_ROOT, 'index.html')));
  assert.ok(body.length > 0);
  assert.ok(body.toString('utf8').trimStart().toLowerCase().startsWith('<!doctype html'));
});

test('dist MIME types', async (context) => {
  const contentTypes = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'application/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.svg': 'image/svg+xml',
    '.png': 'image/png',
    '.ico': 'image/x-icon',
    '.woff2': 'font/woff2',
    '.txt': 'text/plain; charset=utf-8',
    '.map': 'application/json; charset=utf-8',
    '.tmpl': null,
  };
  const serveHandler = createRequire('/usr/lib/node_modules/serve/package.json').resolve('serve-handler');
  const mime = createRequire(serveHandler)('mime-types');
  const failures = [];
  for (const [extension, expected] of Object.entries(contentTypes)) {
    const actual = mime.contentType(`x${extension}`) || null;
    if (actual !== expected) {
      failures.push(`mime-types ${extension}: expected ${expected}, got ${actual}`);
    }
  }

  const files = [];
  function collectFiles(directory = '') {
    for (const entry of readdirSync(join(DIST_ROOT, directory), { withFileTypes: true })) {
      const path = directory ? `${directory}/${entry.name}` : entry.name;
      if (entry.isDirectory()) collectFiles(path);
      if (entry.isFile()) files.push(path);
    }
  }
  collectFiles();
  if (files.length === 0) failures.push(`${DIST_ROOT}: expected regular files, found none`);
  if (!files.includes('index.html')) failures.push('index.html: expected a regular file, found none');

  const server = await startServer((cleanup) => context.after(cleanup));
  for (const file of files.sort()) {
    const extension = extname(file).toLowerCase();
    const hasContentType = Object.hasOwn(contentTypes, extension);
    if (!hasContentType) {
      failures.push(`${file}: expected a listed extension, got ${JSON.stringify(extension)}`);
    }

    try {
      const urlPath = `/${file.split('/').map(encodeURIComponent).join('/')}`;
      const expectedBody = readFileSync(join(DIST_ROOT, file));
      const { response, body } = await fetchFile(server, urlPath);
      if (response.statusCode !== 200) {
        failures.push(`${file}: expected status 200, got ${response.statusCode}`);
      }
      const contentType = response.headers['content-type'] ?? null;
      if (hasContentType && contentType !== contentTypes[extension]) {
        failures.push(`${file}: expected Content-Type ${contentTypes[extension]}, got ${contentType}`);
      }
      if (!body.equals(expectedBody)) {
        let offset = 0;
        while (offset < Math.min(expectedBody.length, body.length) && expectedBody[offset] === body[offset]) {
          offset++;
        }
        failures.push(`${file}: expected byte ${expectedBody[offset] ?? 'EOF'} at offset ${offset} (${expectedBody.length} bytes), got ${body[offset] ?? 'EOF'} (${body.length} bytes)`);
      }
    } catch (error) {
      failures.push(`${file}: expected a readable file and complete HTTP response, got ${error.message}`);
    }
  }

  assert.equal(failures.length, 0, failures.join('\n'));
});

test('SPA route serves index', async () => {
  const server = await startServer(after);
  const expectedBody = readFileSync(join(DIST_ROOT, 'index.html'));

  for (const path of ['/session/42', '/a/b/c/deep', '/viewer?mode=full']) {
    const { response, body } = await fetchFile(server, path);

    assert.equal(response.statusCode, 200, `${path}: expected status 200`);
    assert.deepEqual(body, expectedBody, `${path}: expected index.html bytes`);
    assert.equal(response.headers['content-type'], 'text/html; charset=utf-8', `${path}: expected HTML content type`);
  }
});
