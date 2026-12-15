import {writeFileSync} from 'node:fs';
import {tap} from 'node:test/reporters';

export default async function* nodeTestFloor(source) {
  const files = Object.create(null);

  async function* observeEvents() {
    for await (const event of source) {
      if (event.type === 'test:pass') {
        const {details, file, name} = event.data;
        if (file && name !== file && details?.type !== 'suite') {
          files[file] = (files[file] ?? 0) + 1;
        }
      }
      yield event;
    }
  }

  yield* tap(observeEvents());

  const reportPath = process.env.NODE_TEST_FLOOR_REPORT;
  if (reportPath) {
    writeFileSync(reportPath, JSON.stringify({files}));
  }
}
