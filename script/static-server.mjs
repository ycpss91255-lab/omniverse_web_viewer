import {readFile} from 'node:fs';
import {createServer} from 'node:http';
import {extname, join} from 'node:path';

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
  return createServer((request, response) => {
    if (request.method !== 'GET') {
      response.writeHead(404).end();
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

    function serveFile(file) {
      readFile(file, (error, body) => {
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
        response.writeHead(200).end(body);
      });
    }

    serveFile(path === '/' ? index : join(distRoot, path));
  });
}
