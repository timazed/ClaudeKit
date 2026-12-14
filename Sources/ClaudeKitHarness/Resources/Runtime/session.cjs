'use strict';
const { parentPort, workerData: options, threadId } = require('node:worker_threads');
const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const crypto = require('node:crypto');
parentPort.on('message', command => { if (command === 'close') process.exit(0); });
const emit = event => parentPort.postMessage(event);
const nativeCLI = process.platform === 'darwin' && process.env.CLAUDEKIT_NATIVE_CLI;
if (!nativeCLI) {
  require('./shims/workspace.js').install(options.workspace);
  require('./shims/fetch.js').installWebGlobals();
  require('./shims/wasm-stub.js').install();
  require('./shims/process-title.js').install();
  require('./shims/intl.js').install();
  require('./shims/fs-safe-copy.js').install();
  require('./shims/child_process.js').install();
  require('node:module').syncBuiltinESMExports();
}
// process.exit in a Worker exits that isolate, never the native app's Node host.
process.on('uncaughtException', error => emit({ type: 'host_error', message: options.mode === 'fixture' ? String(error.stack) : 'Unhandled harness error' }));
process.on('unhandledRejection', error => emit({ type: 'host_error', message: options.mode === 'fixture' ? String(error.stack) : 'Unhandled harness rejection' }));
(async () => {
  for (const key of ['ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'CLAUDE_CODE_OAUTH_TOKEN', 'CLAUDE_CODE_SIMPLE',
    'ANTHROPIC_BASE_URL', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY']) delete process.env[key];
  Object.assign(process.env, {
    CLAUDE_CONFIG_DIR: options.configDirectory, XDG_CONFIG_HOME: options.configDirectory,
    XDG_DATA_HOME: options.configDirectory, XDG_STATE_HOME: options.configDirectory,
    XDG_CACHE_HOME: options.cacheDirectory, DISABLE_AUTOUPDATER: '1',
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1', DISABLE_TELEMETRY: '1', DISABLE_ERROR_REPORTING: '1',
    USE_BUILTIN_RIPGREP: '0', TERM: 'dumb', NO_COLOR: '1', SHELL: '/bin/sh'
  });
  if (options.mode === 'fixture') {
    process.env.DEMO_NONCE = options.nonce || crypto.randomUUID();
    const server = await require('./fixture.cjs').start(emit);
    process.env.ANTHROPIC_BASE_URL = `http://127.0.0.1:${server.address().port}`;
    process.env.ANTHROPIC_API_KEY = 'fixture-key-not-a-real-credential';
  } else if (options.mode === 'apiKey') {
    if (!options.apiKey) throw new Error('API key required');
    process.env.ANTHROPIC_API_KEY = options.apiKey;
  } else if (options.mode !== 'account') throw new Error('Unknown authentication mode');
  const args = [...(options.mode === 'account' ? [] : ['--bare']), '-p', '--input-format', 'stream-json',
    '--output-format', 'stream-json', '--verbose', '--replay-user-messages', '--include-partial-messages', '--permission-prompt-tool', 'stdio',
    '--permission-mode', 'default', '--tools', options.webSearch ? 'WebSearch' : '', '--strict-mcp-config', '--mcp-config',
    JSON.stringify({ mcpServers: { ios: { type: 'sdk', name: 'ios' } } }), '--setting-sources', '',
    '--model', options.model || 'claude-sonnet-4-6', '--system-prompt', options.instructions || 'Be helpful and concise.'];
  if (options.webSearch) args.push("--settings", JSON.stringify({ permissions: { ask: ["WebSearch"] } }));
  if (options.outputSchema) args.push("--json-schema", JSON.stringify(options.outputSchema));
  if (options.ephemeral) args.push("--no-session-persistence");
  if (options.resume && !options.ephemeral) args.push('--resume', require('./resume.cjs').resolveResumeTarget(options.configDirectory, options.resume));
  const argv = options.command === 'logout' ? ['auth', 'logout'] : args;
  if (nativeCLI) {
    if (!path.isAbsolute(nativeCLI)) throw new Error('Absolute native CLI path required');
    const pin = require('./macos-pin.json');
    const digest = crypto.createHash('sha256');
    for await (const chunk of fs.createReadStream(nativeCLI)) digest.update(chunk);
    const hash = digest.digest('hex');
    if (hash !== pin.binary_sha256) throw new Error('Native harness checksum mismatch');
    const child = require('node:child_process').spawn(nativeCLI, argv, {
      cwd: options.workspace, stdio: ['pipe', 'pipe', 'ignore']
    });
    process.once('exit', () => { if (child.exitCode === null && !child.signalCode) child.kill('SIGKILL'); });
    child.once('error', () => process.exit(1));
    child.once('close', code => process.exit(code ?? 1));
    child.stdin.on('error', error => { if (error.code !== 'EPIPE') process.exit(1); });
    child.stdout.pipe(process.stdout, { end: false });
    process.stdin.pipe(child.stdin);
    child.once('spawn', () => emit({ type: 'host_runtime', pid: process.pid, threadId,
      platform: process.platform, node: process.version, harnessPID: child.pid,
      harnessVersion: pin.version, harnessSHA256: hash, jitless: false }));
    return;
  }
  const pin = require('./vendor/claude-code/harness-pin.json');
  const adapted = Boolean(pin.binary_sha256);
  const cli = path.join(__dirname, 'vendor/claude-code', adapted ? 'compiled/root/cli' : 'cli.js');
  const hash = crypto.createHash('sha256').update(fs.readFileSync(cli)).digest('hex');
  if (hash !== pin.cli_sha256) throw new Error('Harness checksum mismatch');
  process.argv = ['node', cli, ...argv];
  emit({ type: 'host_runtime', pid: process.pid, threadId, platform: process.platform,
    node: process.version, harnessVersion: pin.version, harnessSHA256: hash,
    jitless: process.execArgv.includes('--jitless') });
  if (adapted) {
    process.env.CLAUDE_CODE_TMPDIR = require('node:os').tmpdir();
    require('./vendor/claude-code/bun.cjs');
    require(cli);
  } else {
    await import(pathToFileURL(cli).href);
  }
})().catch(() => emit({ type: 'host_error', message: 'Harness initialization failed' }));
