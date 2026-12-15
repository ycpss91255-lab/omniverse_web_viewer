import {readFile, realpath, stat} from 'node:fs/promises';
import {createServer} from 'node:http';
import {extname, join, sep} from 'node:path';

const methodNotAllowed = 'HTTP/1.1 405 Method Not Allowed\r\nAllow: GET, HEAD\r\nContent-Length: 0\r\nConnection: close\r\n\r\n';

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

    if (!request.url.startsWith('/') || path.includes('//') || path.includes('\0') || path.includes('\\') || path.split('/').includes('..')) {
      response.writeHead(400).end();
      return;
    }

    const index = join(distRoot, 'index.html');

    async function serveResolvedFile(file) {
      let resolvedFile;
      let body;
      try {
        resolvedFile = await realpath(file);
        const root = await realpath(distRoot);
        const rootPrefix = root.endsWith(sep) ? root : root + sep;
        if (resolvedFile !== root && !resolvedFile.startsWith(rootPrefix)) {
          response.writeHead(403).end();
          return;
        }
        if (!(await stat(resolvedFile)).isFile()) {
          throw new Error('Expected a regular file');
        }
        body = await readFile(resolvedFile);
      } catch {
        if (file !== index) {
          return serveResolvedFile(index);
        }
        response.writeHead(path === '/' ? 500 : 404).end();
        return;
      }

      const contentType = contentTypes[extname(resolvedFile).toLowerCase()];
      if (contentType) {
        response.setHeader('Content-Type', contentType);
      }
      response.setHeader('Content-Length', body.length);
      response.writeHead(200).end(request.method === 'HEAD' ? undefined : body);
    }

    await serveResolvedFile(path === '/' ? index : join(distRoot, path));
  });

  function rejectSocketRequest(request, socket) {
    socket.end(methodNotAllowed);
  }

  server.on('connect', rejectSocketRequest);
  server.on('upgrade', rejectSocketRequest);
  server.on('clientError', (error, socket) => {
    if (!socket.writable) {
      socket.destroy();
      return;
    }

    socket.end(error.code === 'HPE_INVALID_METHOD'
      ? methodNotAllowed
      : 'HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
  });
  return server;
}
