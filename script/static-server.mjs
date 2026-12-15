import {readFile} from 'node:fs';
import {createServer} from 'node:http';
import {join} from 'node:path';

export function createStaticServer(distRoot) {
  return createServer((request, response) => {
    if (request.method !== 'GET' || request.url !== '/') {
      response.writeHead(404).end();
      return;
    }

    readFile(join(distRoot, 'index.html'), (error, index) => {
      if (error) {
        response.writeHead(500).end();
        return;
      }

      response.writeHead(200, {'Content-Type': 'text/html; charset=utf-8'});
      response.end(index);
    });
  });
}
