'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { once } = require('node:events');
const { Worker } = require('node:worker_threads');

test('macOS rejects an unpinned executable before starting a session', {
  skip: process.platform !== 'darwin', timeout: 10000
}, async t => {
  const worker = new Worker(require.resolve('../../Sources/ClaudeKitHarness/Resources/Runtime/session.cjs'), {
    env: { ...process.env, CLAUDEKIT_NATIVE_CLI: '/usr/bin/true' },
    workerData: { mode: 'account', workspace: __dirname, configDirectory: __dirname, cacheDirectory: __dirname }
  });
  t.after(() => worker.terminate());
  const [event] = await once(worker, 'message');
  assert.deepEqual(event, { type: 'host_error', message: 'Harness initialization failed' });
});
