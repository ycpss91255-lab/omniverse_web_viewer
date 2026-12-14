import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export async function captureWindow({ display, outputPath }) {
  await execFileAsync('import', ['-window', 'root', outputPath], {
    env: { ...process.env, DISPLAY: display },
    timeout: 15_000,
  });
}
