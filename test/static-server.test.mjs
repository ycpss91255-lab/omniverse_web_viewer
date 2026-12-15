import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { get } from 'node:http';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { createStaticServer } from '../script/static-server.mjs';

const DIST_ROOT = '/app/stream-only/dist';

test('root serves index', async () => {
  const server = createStaticServer(DIST_ROOT);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  after(() => new Promise((resolve, reject) => {
    server.close((error) => {
      if (error) reject(error);
      else resolve();
    });
  }));

  const response = await new Promise((resolve, reject) => {
    get(`http://127.0.0.1:${server.address().port}/`, resolve).on('error', reject);
  });
  const chunks = [];
  for await (const chunk of response) {
    chunks.push(chunk);
  }
  const body = Buffer.concat(chunks);

  assert.equal(response.statusCode, 200);
  assert.deepEqual(body, readFileSync(join(DIST_ROOT, 'index.html')));
  assert.ok(body.length > 0);
  assert.ok(body.toString('utf8').trimStart().toLowerCase().startsWith('<!doctype html'));
});
