import {readFile} from 'node:fs';
import {realpath} from 'node:fs/promises';
import {createServer} from 'node:http';
import {extname, join, sep} from 'node:path';

const contentTypes = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8',
};

export function createStaticServer(distRoot) {
  const server = createServer(async (request, response) => {
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      response.writeHead(405, {Allow: 'GET, HEAD', 'Content-Length': '0'}).end();
      return;
    }

    let path;
    try {
      path = decodeURIComponent(request.url.split('?', 1)[0]);
    } catch {
      response.writeHead(400).end();
      return;
    }

    if (!request.url.startsWith('/') || path.startsWith('//') || path.includes('\0') || path.split('/').includes('..')) {
      response.writeHead(400).end();
      return;
    }

    const index = join(distRoot, 'index.html');

    function serveFile(file, resolvedFile = file) {
      readFile(resolvedFile, (error, body) => {
        if (error) {
          if (file !== index && ['ENOENT', 'ENOTDIR', 'EISDIR'].includes(error.code)) {
            serveFile(index);
            return;
          }
          response.writeHead(path === '/' ? 500 : 404).end();
          return;
        }

        const contentType = contentTypes[extname(file).toLowerCase()];
        if (contentType) {
          response.setHeader('Content-Type', contentType);
        }
        response.setHeader('Content-Length', body.length);
        if (request.method === 'HEAD') {
          response.writeHead(200).end();
        } else {
          response.writeHead(200).end(body);
        }
      });
    }

    if (path === '/') {
      serveFile(index);
      return;
    }

    const file = join(distRoot, path);
    try {
      const resolvedFile = await realpath(file);
      const root = await realpath(distRoot);
      const rootPrefix = root.endsWith(sep) ? root : root + sep;
      if (resolvedFile !== root && !resolvedFile.startsWith(rootPrefix)) {
        response.writeHead(403).end();
        return;
      }
      serveFile(file, resolvedFile);
    } catch (error) {
      if (['ENOENT', 'ENOTDIR'].includes(error.code)) {
        serveFile(index);
        return;
      }
      response.writeHead(404).end();
    }
  });

  function rejectSocketRequest(request, socket) {
    socket.end('HTTP/1.1 405 Method Not Allowed\r\nAllow: GET, HEAD\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
  }

  server.on('connect', rejectSocketRequest);
  server.on('upgrade', rejectSocketRequest);
  return server;
}
