import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { closeSync, mkdirSync, mkdtempSync, openSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { get } from 'node:http';
import { createRequire } from 'node:module';
import { connect } from 'node:net';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';
import { after, test } from 'node:test';
import { createStaticServer } from '../script/static-server.mjs';

const DIST_ROOT = '/app/stream-only/dist';

async function startServer(cleanup, distRoot = DIST_ROOT) {
  const server = createStaticServer(distRoot);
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

async function fetchFile(server, path, { raw = false } = {}) {
  const host = '127.0.0.1';
  const { port } = server.address();
  const target = raw ? { host, port, path } : `http://${host}:${port}${path}`;
  const response = await new Promise((resolve, reject) => {
    get(target, resolve).on('error', reject);
  });
  const chunks = [];
  for await (const chunk of response) {
    chunks.push(chunk);
  }
  return { response, body: Buffer.concat(chunks) };
}

async function rawRequest(server, requestLine) {
  const bytes = await new Promise((resolve, reject) => {
    const { port } = server.address();
    const socket = connect({ host: '127.0.0.1', port });
    const chunks = [];
    const timeout = setTimeout(() => {
      socket.destroy(new Error(`${requestLine}: timed out waiting for the response to close`));
    }, 2000);

    socket.once('connect', () => {
      socket.write(`${requestLine}\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n`);
    });
    socket.on('data', (chunk) => chunks.push(chunk));
    socket.once('error', reject);
    socket.once('close', () => {
      clearTimeout(timeout);
      resolve(Buffer.concat(chunks));
    });
  });

  const boundary = bytes.indexOf('\r\n\r\n');
  const headerEnd = boundary === -1 ? bytes.length : boundary;
  const bodyStart = boundary === -1 ? bytes.length : boundary + 4;
  const [statusLine, ...headerLines] = bytes.toString('latin1', 0, headerEnd).split('\r\n');
  const status = Number(statusLine.split(' ')[1] ?? 0);
  const headers = {};
  for (const line of headerLines) {
    const separator = line.indexOf(':');
    if (separator !== -1) {
      headers[line.slice(0, separator).toLowerCase()] = line.slice(separator + 1).trim();
    }
  }
  return { status, headers, body: bytes.subarray(bodyStart) };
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

test('missing file-like path serves index', async () => {
  const server = await startServer(after);
  const expectedBody = readFileSync(join(DIST_ROOT, 'index.html'));
  const contentType = 'text/html; charset=utf-8';

  for (const path of ['/missing.js', '/assets/missing.css', '/missing.png']) {
    const { response, body } = await fetchFile(server, path);
    assert.equal(response.statusCode, 200, `GET ${path}: expected status 200`);
    assert.deepEqual(body, expectedBody, `GET ${path}: expected index.html bytes`);
    assert.equal(response.headers['content-type'], contentType, `GET ${path}: expected HTML content type`);

    const head = await rawRequest(server, `HEAD ${path} HTTP/1.1`);
    assert.equal(head.status, 200, `HEAD ${path}: expected status 200`);
    assert.equal(head.headers['content-type'], contentType, `HEAD ${path}: expected HTML content type`);
    assert.equal(head.headers['content-length'], String(expectedBody.length), `HEAD ${path}: expected index.html byte length`);
    assert.equal(head.body.length, 0, `HEAD ${path}: expected an empty body`);
  }
});

test('rejects literal parent traversal', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(base, 'secret.txt'), marker);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  for (const path of ['/../secret.txt', '/assets/../../secret.txt', '/a/b/../../../secret.txt']) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 400, `${path}: expected status 400`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
    assert.ok(!body.toString().includes('OUTSIDE-MARKER-7f3a'), `${path}: response contains the outside marker`);
  }
});

test('rejects encoded parent traversal', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(base, 'secret.txt'), marker);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const rejectedPaths = [
    '/%2e%2e/secret.txt',
    '/%2E%2E/secret.txt',
    '/..%2fsecret.txt',
    '/assets/%2e%2e/%2e%2e/secret.txt',
    '/%',
    '/%zz',
    '/a%00b',
  ];
  for (const path of rejectedPaths) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 400, `${path}: expected status 400`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
  }

  const path = '/%252e%252e/secret.txt';
  const { response, body } = await fetchFile(server, path, { raw: true });

  assert.equal(response.statusCode, 200, `${path}: expected status 200`);
  assert.deepEqual(body, index, `${path}: expected index.html bytes`);
  assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
});

test('rejects absolute paths', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(base, 'secret.txt'), marker);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const rejectedPaths = [
    '//etc/passwd',
    '/%2fetc%2fpasswd',
    '/%2Fetc%2Fpasswd',
    '/' + join(base, 'secret.txt'),
    'http://127.0.0.1/index.html',
    'http://127.0.0.1/../secret.txt',
  ];
  for (const path of rejectedPaths) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 400, `${path}: expected status 400`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
  }
});

test('rejects backslash paths', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(base, 'secret.txt'), marker);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const rejectedPaths = [
    '/%5c..%5csecret.txt',
    '/%5C..%5Csecret.txt',
    '/a%5cb',
    '/assets%5c..%5c..%5csecret.txt',
    '/..%5csecret.txt',
  ];
  for (const path of rejectedPaths) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 400, `${path}: expected status 400`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
  }
});

test('rejects escaping symlink', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  mkdirSync(join(base, 'outside'));
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(base, 'secret.txt'), marker);
  writeFileSync(join(base, 'outside', 'inner.txt'), marker);
  symlinkSync(join(base, 'secret.txt'), join(distRoot, 'link.txt'));
  symlinkSync(join(base, 'outside'), join(distRoot, 'linkdir'), 'dir');

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  for (const path of ['/link.txt', '/linkdir/inner.txt', '/linkdir']) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 403, `${path}: expected status 403`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
  }
});

test('rejects other methods', async (context) => {
  const distRoot = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(distRoot, { recursive: true, force: true }));
  writeFileSync(join(distRoot, 'index.html'), '<!doctype html><title>index</title>');

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const requestLines = [
    'POST / HTTP/1.1',
    'PUT /index.html HTTP/1.1',
    'DELETE /index.html HTTP/1.1',
    'OPTIONS / HTTP/1.1',
    'PATCH / HTTP/1.1',
    'POST /../x HTTP/1.1',
    'POST /%zz HTTP/1.1',
    'CONNECT 127.0.0.1:80 HTTP/1.1',
  ];
  for (const requestLine of requestLines) {
    const { status, headers, body } = await rawRequest(server, requestLine);

    assert.equal(status, 405, `${requestLine}: expected status 405, got ${status}`);
    assert.equal(headers.allow, 'GET, HEAD', `${requestLine}: expected Allow: GET, HEAD`);
    assert.equal(headers['content-length'], '0', `${requestLine}: expected Content-Length: 0`);
    assert.equal(body.length, 0, `${requestLine}: expected an empty body`);
  }
});

test('HEAD matches GET headers', async (context) => {
  const distRoot = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(distRoot, { recursive: true, force: true }));
  const index = '<!doctype html><title>index</title>';
  const app = 'console.log("head-test");';
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(distRoot, 'app.js'), app);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const datePattern = /^[A-Z][a-z]{2}, \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT$/;
  const resources = [
    { path: '/app.js', file: 'app.js', literal: app },
    { path: '/', file: 'index.html', literal: index },
    { path: '/session/42', file: 'index.html', literal: index },
  ];
  for (const { path, file, literal } of resources) {
    const getResponse = await rawRequest(server, `GET ${path} HTTP/1.1`);
    const headResponse = await rawRequest(server, `HEAD ${path} HTTP/1.1`);
    const { date: getDate, ...getHeaders } = getResponse.headers;
    const { date: headDate, ...headHeaders } = headResponse.headers;
    const expectedLength = String(Buffer.byteLength(literal));

    assert.equal(getResponse.status, 200, `GET ${path}: expected status 200`);
    assert.equal(headResponse.status, 200, `HEAD ${path}: expected status 200`);
    assert.deepEqual(headHeaders, getHeaders, `HEAD ${path}: expected the same non-Date headers as GET`);
    assert.match(getDate ?? '', datePattern, `GET ${path}: expected a valid Date header`);
    assert.match(headDate ?? '', datePattern, `HEAD ${path}: expected a valid Date header`);
    assert.equal(getHeaders['content-length'], expectedLength, `GET ${path}: expected Content-Length to equal the file size`);
    assert.equal(headHeaders['content-length'], expectedLength, `HEAD ${path}: expected Content-Length to equal the file size`);
    assert.ok(!Object.hasOwn(getHeaders, 'transfer-encoding'), `GET ${path}: expected no Transfer-Encoding header`);
    assert.ok(!Object.hasOwn(headHeaders, 'transfer-encoding'), `HEAD ${path}: expected no Transfer-Encoding header`);
    assert.equal(headResponse.body.length, 0, `HEAD ${path}: expected zero body bytes`);
    assert.deepEqual(getResponse.body, readFileSync(join(distRoot, file)), `GET ${path}: expected the fixture bytes`);
  }
});

test('rejects escaping index symlink', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const marker = 'OUTSIDE-MARKER-9c1d';
  mkdirSync(distRoot);
  writeFileSync(join(base, 'secret.html'), marker);
  symlinkSync(join(base, 'secret.html'), join(distRoot, 'index.html'));

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  for (const path of ['/', '/missing', '/missing.js', '/a/b/c']) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 403, `${path}: expected status 403`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
  }
});

test('rejects unknown and lowercase methods', async (context) => {
  const distRoot = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(distRoot, { recursive: true, force: true }));
  writeFileSync(join(distRoot, 'index.html'), '<!doctype html><title>index</title>');

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const requestLines = [
    'get / HTTP/1.1',
    'head / HTTP/1.1',
    'post / HTTP/1.1',
    'FOO / HTTP/1.1',
    'BREW /index.html HTTP/1.1',
  ];
  for (const requestLine of requestLines) {
    const { status, headers, body } = await rawRequest(server, requestLine);

    assert.equal(status, 405, `${requestLine}: expected status 405, got ${status}`);
    assert.equal(headers.allow, 'GET, HEAD', `${requestLine}: expected Allow: GET, HEAD`);
    assert.equal(headers['content-length'], '0', `${requestLine}: expected Content-Length: 0`);
    assert.equal(body.length, 0, `${requestLine}: expected an empty body`);
  }
});

test('non-regular file falls back to index', async (context) => {
  const distRoot = mkdtempSync(join(tmpdir(), 'static-server-'));
  const fifoPath = join(distRoot, 'pipe.txt');
  const index = Buffer.from('<!doctype html><title>index</title>');
  let fifoCreated = false;
  context.after(() => {
    try {
      if (fifoCreated) closeSync(openSync(fifoPath, 'r+'));
    } finally {
      rmSync(distRoot, { recursive: true, force: true });
    }
  });
  writeFileSync(join(distRoot, 'index.html'), index);
  execFileSync('mkfifo', [fifoPath]);
  fifoCreated = true;

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const { status, headers, body } = await rawRequest(server, 'GET /pipe.txt HTTP/1.1');

  assert.equal(status, 200);
  assert.deepEqual(body, index);
  assert.equal(headers['content-type'], 'text/html; charset=utf-8');

  const root = await rawRequest(server, 'GET / HTTP/1.1');
  assert.equal(root.status, 200);
  assert.deepEqual(root.body, index);
});

test('rejects repeated slashes', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const app = Buffer.from('console.log(1);');
  const marker = 'OUTSIDE-MARKER-7f3a';
  mkdirSync(distRoot);
  mkdirSync(join(distRoot, 'assets'));
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(distRoot, 'assets', 'app.js'), app);
  writeFileSync(join(base, 'secret.txt'), marker);

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const rejectedPaths = [
    '/assets//app.js',
    '/a//b',
    '/session//42',
    '//assets/app.js',
    '/assets///app.js',
  ];
  for (const path of rejectedPaths) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 400, `${path}: expected status 400`);
    assert.ok(!body.includes(marker), `${path}: response contains outside marker bytes`);
    assert.notDeepEqual(body, index, `${path}: response contains the index.html bytes`);
  }

  for (const path of ['/assets/app.js', '/assets/app.js?v=1']) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 200, `${path}: expected status 200`);
    assert.deepEqual(body, app, `${path}: expected the app.js bytes`);
  }
});

test('serves in-dist symlink with target content type', async (context) => {
  const base = mkdtempSync(join(tmpdir(), 'static-server-'));
  context.after(() => rmSync(base, { recursive: true, force: true }));
  const distRoot = join(base, 'dist');
  const index = Buffer.from('<!doctype html><title>index</title>');
  const real = Buffer.from('INSIDE-CONTENT-1');
  mkdirSync(distRoot);
  mkdirSync(join(distRoot, 'sub'));
  writeFileSync(join(distRoot, 'index.html'), index);
  writeFileSync(join(distRoot, 'real.txt'), real);
  symlinkSync(join(distRoot, 'real.txt'), join(distRoot, 'alias.js'));
  symlinkSync(join(distRoot, 'real.txt'), join(distRoot, 'alias.html'));
  symlinkSync('index.html', join(distRoot, 'page.js'));

  const server = await startServer((cleanup) => context.after(cleanup), distRoot);
  const cases = [
    ['/alias.js', 'text/plain; charset=utf-8', real],
    ['/alias.html', 'text/plain; charset=utf-8', real],
    ['/page.js', 'text/html; charset=utf-8', index],
  ];
  for (const [path, contentType, expectedBody] of cases) {
    const { response, body } = await fetchFile(server, path, { raw: true });

    assert.equal(response.statusCode, 200, `${path}: expected status 200`);
    assert.equal(response.headers['content-type'], contentType, `${path}: expected target Content-Type`);
    assert.deepEqual(body, expectedBody, `${path}: expected target file bytes`);
  }
});

test('missing index answers 404 consistently', async (context) => {
  const app = Buffer.from('console.log(1);');
  const requestLines = [
    'GET / HTTP/1.1',
    'GET /missing HTTP/1.1',
    'GET /missing.js HTTP/1.1',
    'GET /a/b/c HTTP/1.1',
  ];

  for (const scenario of ['index.html absent', 'index.html is a directory']) {
    const distRoot = mkdtempSync(join(tmpdir(), 'static-server-'));
    context.after(() => rmSync(distRoot, { recursive: true, force: true }));
    writeFileSync(join(distRoot, 'app.js'), app);
    if (scenario === 'index.html is a directory') {
      mkdirSync(join(distRoot, 'index.html'));
    }

    const server = await startServer((cleanup) => context.after(cleanup), distRoot);
    for (const requestLine of requestLines) {
      const { status, body } = await rawRequest(server, requestLine);
      const label = `${scenario}, ${requestLine}`;

      assert.equal(status, 404, `${label}: expected status 404, got ${status}`);
      assert.ok(!body.toString().includes(distRoot), `${label}: response contains the dist path`);
    }

    if (scenario === 'index.html absent') {
      const appRequestLine = 'GET /app.js HTTP/1.1';
      const appResponse = await rawRequest(server, appRequestLine);
      assert.equal(appResponse.status, 200, `${scenario}, ${appRequestLine}: expected status 200`);
      assert.deepEqual(appResponse.body, app, `${scenario}, ${appRequestLine}: expected the app.js bytes`);

      const headRequestLine = 'HEAD / HTTP/1.1';
      const headResponse = await rawRequest(server, headRequestLine);
      assert.equal(headResponse.status, 404, `${scenario}, ${headRequestLine}: expected status 404`);
      assert.equal(headResponse.body.length, 0, `${scenario}, ${headRequestLine}: expected an empty body`);
    }
  }
});
