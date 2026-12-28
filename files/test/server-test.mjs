import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const PORT = 18787;

function listen(server) {
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => resolve(server.address().port));
  });
}

async function waitForHealth(port = PORT) {
  const deadline = Date.now() + 8000;
  let lastError;
  while (Date.now() < deadline) {
    try {
      const response = await fetch(`http://127.0.0.1:${port}/healthz`);
      if (response.ok) return;
      lastError = new Error(`health status ${response.status}`);
    } catch (error) {
      lastError = error;
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw lastError || new Error('proxy did not become healthy');
}

test('fails over from a rate-limited lane without a client restart', async (t) => {
  const seen = [];
  const upstreamA = http.createServer((req, res) => {
    seen.push(`a:${req.url}`);
    res.writeHead(429, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { type: 'rate_limit_error', message: 'quota exhausted' } }));
  });
  const upstreamB = http.createServer((req, res) => {
    seen.push(`b:${req.url}`);
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const parsed = JSON.parse(body);
      assert.equal(parsed.model, 'mapped-model-b');
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ id: 'ok', object: 'chat.completion', choices: [] }));
    });
  });
  t.after(() => { upstreamA.close(); upstreamB.close(); });
  const portA = await listen(upstreamA);
  const portB = await listen(upstreamB);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'opencode-autofailover-'));
  const config = path.join(dir, 'config.jsonc');
  const secrets = path.join(dir, 'secrets.env');
  fs.writeFileSync(secrets, 'TEST_UPSTREAM_KEY=test\n', { mode: 0o600 });
  fs.writeFileSync(config, JSON.stringify({
    listen: { host: '127.0.0.1', port: PORT },
    localApiKey: 'test-local',
    retryStatuses: [429],
    rateLimitCooldownMs: 60000,
    networkCooldownMs: 1000,
    exposedModels: { auto: 'Auto' },
    lanes: [
      { id: 'a', baseURL: `http://127.0.0.1:${portA}/v1`, apiKeyEnv: 'TEST_UPSTREAM_KEY', models: { auto: 'mapped-model-a' } },
      { id: 'b', baseURL: `http://127.0.0.1:${portB}/v1`, apiKeyEnv: 'TEST_UPSTREAM_KEY', models: { auto: 'mapped-model-b' } },
    ],
  }), { mode: 0o600 });

  const child = spawn(process.execPath, [path.join(ROOT, 'src', 'server.mjs'), '--config', config, '--secrets', secrets], {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let childOutput = '';
  child.stdout.on('data', (chunk) => { childOutput += chunk; });
  child.stderr.on('data', (chunk) => { childOutput += chunk; });
  t.after(() => { child.kill('SIGTERM'); });

  await waitForHealth();

  const models = await fetch(`http://127.0.0.1:${PORT}/v1/models`, {
    headers: { authorization: 'Bearer test-local' },
  });
  assert.equal(models.status, 200);
  assert.deepEqual((await models.json()).data.map((model) => model.id), ['auto']);

  const response = await fetch(`http://127.0.0.1:${PORT}/v1/chat/completions`, {
    method: 'POST',
    headers: {
      authorization: 'Bearer test-local',
      'content-type': 'application/json',
    },
    body: JSON.stringify({ model: 'auto', messages: [{ role: 'user', content: 'hello' }] }),
  });

  const responseText = await response.text();
  assert.equal(response.status, 200, responseText);
  assert.equal(response.headers.get('x-autofailover-lane'), 'b');
  assert.equal(JSON.parse(responseText).id, 'ok');
  assert.deepEqual(seen, ['a:/v1/chat/completions', 'b:/v1/chat/completions']);

  const status = await fetch(`http://127.0.0.1:${PORT}/status`, {
    headers: { authorization: 'Bearer test-local' },
  });
  const statusBody = await status.json();
  assert.equal(statusBody.lanes.find((lane) => lane.id === 'a').cooling, true);
  assert.equal(statusBody.lanes.find((lane) => lane.id === 'b').successes, 1);
  assert.match(childOutput, /lane failed; trying next lane/);
});


test('hot-reloads config and streams SSE responses', async (t) => {
  const port = 18788;
  const upstreamBodies = [];
  const upstream = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      upstreamBodies.push(JSON.parse(body));
      res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' });
      res.write('data: {"choices":[{"delta":{"content":"hello"}}]}\n\n');
      setTimeout(() => {
        res.write('data: [DONE]\n\n');
        res.end();
      }, 20);
    });
  });
  t.after(() => upstream.close());
  const upstreamPort = await listen(upstream);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'opencode-autofailover-hotreload-'));
  const config = path.join(dir, 'config.jsonc');
  const secrets = path.join(dir, 'secrets.env');
  const writeConfig = (aliases) => fs.writeFileSync(config, JSON.stringify({
    listen: { host: '127.0.0.1', port },
    localApiKey: 'test-local',
    exposedModels: Object.fromEntries(aliases.map((alias) => [alias, alias])),
    lanes: [
      {
        id: 'streamlane',
        baseURL: `http://127.0.0.1:${upstreamPort}/v1`,
        requiresKey: false,
        models: Object.fromEntries(aliases.map((alias) => [alias, `upstream-${alias}`])),
      },
    ],
  }), { mode: 0o600 });
  fs.writeFileSync(secrets, '', { mode: 0o600 });
  writeConfig(['auto']);

  const child = spawn(process.execPath, [path.join(ROOT, 'src', 'server.mjs'), '--config', config, '--secrets', secrets], {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  t.after(() => { child.kill('SIGTERM'); });
  await waitForHealth(port);

  writeConfig(['auto', 'auto2']);
  const deadline = Date.now() + 6000;
  let aliases = [];
  while (Date.now() < deadline) {
    const modelsResponse = await fetch(`http://127.0.0.1:${port}/v1/models`, {
      headers: { authorization: 'Bearer test-local' },
    });
    aliases = (await modelsResponse.json()).data.map((model) => model.id);
    if (aliases.includes('auto2')) break;
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  assert.deepEqual(aliases.sort(), ['auto', 'auto2']);

  const response = await fetch(`http://127.0.0.1:${port}/v1/chat/completions`, {
    method: 'POST',
    headers: {
      authorization: 'Bearer test-local',
      'content-type': 'application/json',
    },
    body: JSON.stringify({ model: 'auto2', stream: true, messages: [] }),
  });
  const text = await response.text();
  assert.equal(response.status, 200);
  assert.match(response.headers.get('content-type') || '', /text\/event-stream/);
  assert.match(text, /hello/);
  assert.match(text, /\[DONE\]/);
  assert.equal(upstreamBodies.at(-1).model, 'upstream-auto2');
});
