#!/usr/bin/env node
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import {
  DEFAULT_PORT,
  defaultConfigPath,
  defaultSecretsPath,
  expandHome,
  interpolateEnv,
  laneApiKey,
  normalizeConfig,
  parseEnvFile,
  readJsoncFile,
} from './config.mjs';

const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const arg = process.argv[i];
  if (arg.startsWith('--')) {
    const key = arg.slice(2);
    const next = process.argv[i + 1];
    if (next && !next.startsWith('--')) {
      args.set(key, next);
      i += 1;
    } else {
      args.set(key, true);
    }
  }
}

const configPath = expandHome(args.get('config') || process.env.OPENCODE_AUTOFAILOVER_CONFIG || defaultConfigPath());
const secretsPath = expandHome(args.get('secrets') || process.env.OPENCODE_AUTOFAILOVER_SECRETS || defaultSecretsPath(configPath));

let runtime = loadRuntime();
let laneStates = new Map();
let managedEnvKeys = new Set();
let roundRobin = 0;
let startedAt = Date.now();
let requestCounter = 0;
let reloadTimer;

function timestamp() {
  return new Date().toISOString();
}

function log(level, message, meta) {
  const suffix = meta ? ` ${JSON.stringify(meta)}` : '';
  console[level === 'error' ? 'error' : 'log'](`${timestamp()} ${level.toUpperCase()} ${message}${suffix}`);
}

function loadRuntime() {
  const raw = fs.existsSync(configPath) ? readJsoncFile(configPath) : {};
  return {
    path: configPath,
    secretsPath,
    config: normalizeConfig(raw),
    secrets: parseEnvFile(secretsPath),
  };
}

function applySecrets(secrets) {
  for (const key of managedEnvKeys) delete process.env[key];
  managedEnvKeys = new Set(Object.keys(secrets));
  for (const [key, value] of Object.entries(secrets)) process.env[key] = value;
}

function reload(reason = 'file-change') {
  try {
    const previousStates = laneStates;
    runtime = loadRuntime();
    applySecrets(runtime.secrets);
    laneStates = new Map();
    for (const lane of runtime.config.lanes) {
      const old = previousStates.get(lane.id);
      laneStates.set(lane.id, old || freshLaneState());
    }
    log('info', 'configuration reloaded', {
      reason,
      lanes: runtime.config.lanes.map((lane) => lane.id),
      port: runtime.config.listen.port,
    });
  } catch (error) {
    log('error', 'configuration reload failed; keeping previous config', { error: errorMessage(error) });
  }
}

function queueReload(reason) {
  clearTimeout(reloadTimer);
  reloadTimer = setTimeout(() => reload(reason), 250);
}

applySecrets(runtime.secrets);
for (const lane of runtime.config.lanes) laneStates.set(lane.id, freshLaneState());
fs.watchFile(configPath, { interval: 1500 }, () => queueReload('config'));
fs.watchFile(secretsPath, { interval: 1500 }, () => queueReload('secrets'));

function freshLaneState() {
  return {
    failures: 0,
    successes: 0,
    requests: 0,
    cooldownUntil: 0,
    lastStatus: null,
    lastError: '',
    lastLatencyMs: null,
    lastUsedAt: null,
  };
}

function errorMessage(error) {
  if (!error) return 'unknown error';
  if (error instanceof Error) return error.message;
  return String(error);
}

function stateFor(lane) {
  let state = laneStates.get(lane.id);
  if (!state) {
    state = freshLaneState();
    laneStates.set(lane.id, state);
  }
  return state;
}

function laneUsable(lane) {
  const apiKey = laneApiKey(lane);
  return !lane.requiresKey || Boolean(apiKey);
}

function laneSupportsModel(lane, model) {
  if (!lane.models) return true;
  return Object.hasOwn(lane.models, model) || Object.hasOwn(lane.models, '*');
}

function laneModel(lane, requestedModel) {
  const mapped = lane.models?.[requestedModel] ?? lane.models?.['*'];
  if (mapped === undefined) return requestedModel;
  return String(mapped).replaceAll('{model}', requestedModel);
}

function cooling(state, now = Date.now()) {
  return state.cooldownUntil > now;
}

function eligibleLanes(model) {
  const lanes = runtime.config.lanes.filter((lane) => lane.enabled && laneUsable(lane) && laneSupportsModel(lane, model));
  const now = Date.now();
  const available = lanes.filter((lane) => !cooling(stateFor(lane), now));
  const pool = available.length > 0 ? available : lanes;
  if (pool.length === 0) return [];
  const offset = roundRobin % pool.length;
  return [...pool.slice(offset), ...pool.slice(0, offset)];
}

function configuredAliases() {
  const aliases = new Map(Object.entries(runtime.config.exposedModels || {}));
  for (const lane of runtime.config.lanes) {
    for (const key of Object.keys(lane.models || {})) {
      if (key !== '*' && !aliases.has(key)) aliases.set(key, `${key} (${lane.id})`);
    }
  }
  if (aliases.size === 0) aliases.set('auto', 'Automatic failover');
  return aliases;
}

function sendJson(res, status, value, extraHeaders = {}) {
  const body = Buffer.from(`${JSON.stringify(value, null, 2)}\n`);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': body.length,
    'cache-control': 'no-store',
    ...extraHeaders,
  });
  res.end(body);
}

function sendError(res, status, message, type = 'api_error', extra = {}) {
  sendJson(res, status, {
    error: {
      message,
      type,
      ...extra,
    },
  });
}

function localAuthOk(req) {
  const expected = runtime.config.localApiKey;
  if (!expected) return true;
  const auth = String(req.headers.authorization || '');
  const apiKey = String(req.headers['x-api-key'] || '');
  return auth === `Bearer ${expected}` || apiKey === expected;
}

function cors(res) {
  res.writeHead(204, {
    'access-control-allow-origin': '*',
    'access-control-allow-methods': 'GET,POST,PUT,PATCH,DELETE,OPTIONS',
    'access-control-allow-headers': 'authorization,content-type,x-api-key,openai-beta,anthropic-beta',
    'access-control-max-age': '86400',
  });
  res.end();
}

async function readRequestBody(req, limit) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > limit) {
      const error = new Error(`request body exceeds ${limit} bytes`);
      error.code = 'BODY_TOO_LARGE';
      throw error;
    }
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

function requestModel(bodyBuffer) {
  if (!bodyBuffer.length) return 'auto';
  try {
    const parsed = JSON.parse(bodyBuffer.toString('utf8'));
    return typeof parsed.model === 'string' && parsed.model ? parsed.model : 'auto';
  } catch {
    return 'auto';
  }
}

function withMappedModel(bodyBuffer, upstreamModel, requestContentType) {
  if (!bodyBuffer.length || !String(requestContentType || '').includes('json')) return bodyBuffer;
  try {
    const parsed = JSON.parse(bodyBuffer.toString('utf8'));
    parsed.model = upstreamModel;
    return Buffer.from(JSON.stringify(parsed));
  } catch {
    return bodyBuffer;
  }
}

function upstreamPath(pathname) {
  if (pathname === '/v1') return '/';
  if (pathname.startsWith('/v1/')) return pathname.slice(3);
  return pathname;
}

function upstreamUrl(lane, url) {
  return `${lane.baseURL}${upstreamPath(url.pathname)}${url.search}`;
}

const REQUEST_HEADER_DENYLIST = new Set([
  'host',
  'authorization',
  'x-api-key',
  'content-length',
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
]);

const RESPONSE_HEADER_DENYLIST = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'content-length',
  'content-encoding',
]);

function upstreamHeaders(req, lane) {
  const headers = new Headers();
  for (const [key, value] of Object.entries(req.headers)) {
    if (REQUEST_HEADER_DENYLIST.has(key.toLowerCase()) || value === undefined) continue;
    headers.set(key, Array.isArray(value) ? value.join(', ') : String(value));
  }
  headers.set('accept-encoding', 'identity');
  if (!headers.has('content-type')) headers.set('content-type', 'application/json');
  const apiKey = laneApiKey(lane);
  if (apiKey) {
    headers.set(String(lane.authHeader || 'authorization').toLowerCase(), `${lane.authScheme ?? 'Bearer'} ${apiKey}`);
  }
  for (const [key, value] of Object.entries(lane.headers || {})) {
    headers.set(key.toLowerCase(), String(interpolateEnv(value)));
  }
  return headers;
}

function responseHeaders(headers, extra = {}) {
  const out = {};
  for (const [key, value] of headers.entries()) {
    if (!RESPONSE_HEADER_DENYLIST.has(key.toLowerCase())) out[key] = value;
  }
  out['cache-control'] = 'no-store';
  Object.assign(out, extra);
  return out;
}

function parseResetHeader(value) {
  if (!value) return 0;
  const raw = String(value).trim();
  const numeric = Number(raw);
  if (Number.isFinite(numeric)) {
    if (numeric > 1_000_000_000_000) return Math.max(0, numeric - Date.now());
    if (numeric > 1_000_000_000) return Math.max(0, numeric * 1000 - Date.now());
    return Math.max(0, numeric * 1000);
  }
  const date = Date.parse(raw);
  return Number.isFinite(date) ? Math.max(0, date - Date.now()) : 0;
}

function retryAfterMs(headers) {
  const candidates = [
    headers.get('retry-after-ms'),
    headers.get('x-ratelimit-reset-requests'),
    headers.get('x-ratelimit-reset'),
    headers.get('retry-after'),
  ];
  for (const candidate of candidates) {
    const ms = parseResetHeader(candidate);
    if (ms > 0) return ms;
  }
  return 0;
}

function bodyLooksRetryable(text) {
  if (!text) return false;
  return runtime.config.retryErrorPatterns.some((pattern) => {
    try {
      return new RegExp(pattern, 'i').test(text);
    } catch {
      return false;
    }
  });
}

function cooldownFor(status, headers, text, networkError = false) {
  const hinted = headers ? retryAfterMs(headers) : 0;
  if (hinted > 0) return Math.min(hinted, 60 * 60 * 1000);
  if (networkError) return runtime.config.networkCooldownMs;
  if (status === 401 || status === 403) return runtime.config.authCooldownMs;
  if (status === 402 || status === 429 || bodyLooksRetryable(text)) return runtime.config.rateLimitCooldownMs;
  return runtime.config.cooldownMs;
}

function markFailure(lane, status, headers, text, networkError = false, applyCooldown = true) {
  const state = stateFor(lane);
  state.failures += 1;
  state.lastStatus = status;
  state.lastError = String(text || '').replace(/\s+/g, ' ').slice(0, 500);
  if (applyCooldown) state.cooldownUntil = Date.now() + cooldownFor(status, headers, text, networkError);
}

function markSuccess(lane, latencyMs, status = 200) {
  const state = stateFor(lane);
  state.successes += 1;
  state.failures = 0;
  state.cooldownUntil = 0;
  state.lastStatus = status;
  state.lastError = '';
  state.lastLatencyMs = latencyMs;
  state.lastUsedAt = new Date().toISOString();
  roundRobin += 1;
}

function statusSnapshot() {
  const now = Date.now();
  return {
    ok: true,
    uptimeSeconds: Math.floor((now - startedAt) / 1000),
    configPath: runtime.path,
    listen: runtime.config.listen,
    aliases: Object.keys(configuredAliases()),
    lanes: runtime.config.lanes.map((lane) => {
      const state = stateFor(lane);
      return {
        id: lane.id,
        enabled: lane.enabled,
        usable: laneUsable(lane),
        baseURL: lane.baseURL,
        models: lane.models ? Object.keys(lane.models) : ['*'],
        cooling: cooling(state, now),
        cooldownUntil: state.cooldownUntil ? new Date(state.cooldownUntil).toISOString() : null,
        requests: state.requests,
        successes: state.successes,
        failures: state.failures,
        lastStatus: state.lastStatus,
        lastError: state.lastError,
        lastLatencyMs: state.lastLatencyMs,
        lastUsedAt: state.lastUsedAt,
      };
    }),
  };
}

function isRetryable(status, text) {
  return runtime.config.retryStatuses.includes(status) || status >= 500 || bodyLooksRetryable(text);
}

async function pipeUpstreamResponse(res, response, lane, attempts, started) {
  res.writeHead(response.status, responseHeaders(response.headers, {
    'x-autofailover-lane': lane.id,
    'x-autofailover-attempts': String(attempts),
  }));
  if (!response.body) {
    markSuccess(lane, Date.now() - started, response.status);
    res.end();
    return;
  }
  try {
    await pipeline(Readable.fromWeb(response.body), res);
    markSuccess(lane, Date.now() - started, response.status);
  } catch (error) {
    if (!res.headersSent) sendError(res, 502, errorMessage(error), 'upstream_stream_error');
    else res.destroy(error);
  }
}

function sendConsumedUpstreamError(res, response, bodyText, lane, attempts) {
  const headers = responseHeaders(response.headers, {
    'x-autofailover-lane': lane.id,
    'x-autofailover-attempts': String(attempts),
  });
  const body = Buffer.from(bodyText || '');
  headers['content-length'] = body.length;
  res.writeHead(response.status, headers);
  res.end(body);
}

async function proxyRequest(req, res, url, bodyBuffer) {
  const requestedModel = requestModel(bodyBuffer);
  const lanes = eligibleLanes(requestedModel);
  if (lanes.length === 0) {
    sendError(res, 503, `No enabled lane can serve model "${requestedModel}"`, 'no_lane_available', {
      requestedModel,
      lanes: runtime.config.lanes.map((lane) => lane.id),
    });
    return;
  }

  let lastStatus = 502;
  let lastBody = '';
  let attempts = 0;

  for (const lane of lanes) {
    attempts += 1;
    const state = stateFor(lane);
    state.requests += 1;
    const upstreamModel = laneModel(lane, requestedModel);
    const upstreamBody = withMappedModel(bodyBuffer, upstreamModel, req.headers['content-type']);
    const started = Date.now();
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(new Error(`upstream request exceeded ${runtime.config.requestTimeoutMs}ms`)), runtime.config.requestTimeoutMs);
    const abortOnClose = () => controller.abort(new Error('client disconnected'));
    req.once('aborted', abortOnClose);
    res.once('close', abortOnClose);

    try {
      const response = await fetch(upstreamUrl(lane, url), {
        method: req.method,
        headers: upstreamHeaders(req, lane),
        body: ['GET', 'HEAD'].includes(req.method || 'GET') ? undefined : upstreamBody,
        signal: controller.signal,
        redirect: 'manual',
      });

      if (!response.ok) {
        const text = await response.text();
        clearTimeout(timeout);
        req.off('aborted', abortOnClose);
        res.off('close', abortOnClose);
        lastStatus = response.status;
        lastBody = text;
        if (!isRetryable(response.status, text)) {
          markFailure(lane, response.status, response.headers, text, false, false);
          sendConsumedUpstreamError(res, response, text, lane, attempts);
          return;
        }
        markFailure(lane, response.status, response.headers, text);
        log('info', 'lane failed; trying next lane', {
          lane: lane.id,
          status: response.status,
          model: requestedModel,
          upstreamModel,
        });
        continue;
      }

      await pipeUpstreamResponse(res, response, lane, attempts, started);
      clearTimeout(timeout);
      req.off('aborted', abortOnClose);
      res.off('close', abortOnClose);
      return;
    } catch (error) {
      clearTimeout(timeout);
      req.off('aborted', abortOnClose);
      res.off('close', abortOnClose);
      if (res.writableEnded || res.destroyed) return;
      lastStatus = 502;
      lastBody = errorMessage(error);
      markFailure(lane, 0, null, lastBody, true);
      log('info', 'lane network failure; trying next lane', {
        lane: lane.id,
        error: lastBody,
        model: requestedModel,
        upstreamModel,
      });
    }
  }

  sendError(res, lastStatus === 0 ? 502 : lastStatus, `All failover lanes failed for model "${requestedModel}"`, 'all_lanes_failed', {
    requestedModel,
    attempts,
    upstreamError: String(lastBody || '').slice(0, 2000),
  });
}

function laneStatusesForLog() {
  return runtime.config.lanes.map((lane) => {
    const state = stateFor(lane);
    return `${lane.id}${cooling(state) ? '(cooldown)' : ''}`;
  }).join(', ');
}

const server = http.createServer(async (req, res) => {
  const requestId = ++requestCounter;
  const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);

  try {
    if (req.method === 'OPTIONS') {
      cors(res);
      return;
    }

    if (url.pathname === '/healthz') {
      sendJson(res, 200, { ok: true, lanes: laneStatusesForLog() });
      return;
    }

    if (!localAuthOk(req)) {
      sendError(res, 401, 'Invalid local API key', 'authentication_error');
      return;
    }

    if (url.pathname === '/status') {
      sendJson(res, 200, statusSnapshot());
      return;
    }

    if (url.pathname === '/v1/models' && req.method === 'GET') {
      const data = [...configuredAliases().entries()].map(([id, description]) => ({
        id,
        object: 'model',
        created: 0,
        owned_by: 'opencode-autofailover',
        description,
      }));
      sendJson(res, 200, { object: 'list', data });
      return;
    }

    if (!url.pathname.startsWith('/v1/')) {
      sendError(res, 404, 'Not found', 'not_found');
      return;
    }

    const bodyBuffer = ['GET', 'HEAD'].includes(req.method || 'GET') ? Buffer.alloc(0) : await readRequestBody(req, runtime.config.maxRequestBytes);
    await proxyRequest(req, res, url, bodyBuffer);
  } catch (error) {
    if (error?.code === 'BODY_TOO_LARGE') {
      sendError(res, 413, errorMessage(error), 'request_too_large');
      return;
    }
    log('error', 'request failed', { requestId, path: url.pathname, error: errorMessage(error) });
    if (!res.headersSent) sendError(res, 500, errorMessage(error), 'internal_error');
    else res.destroy(error);
  }
});

server.listen(runtime.config.listen.port, runtime.config.listen.host, () => {
  log('info', 'opencode-autofailover listening', {
    url: `http://${runtime.config.listen.host}:${runtime.config.listen.port}/v1`,
    config: runtime.path,
    lanes: runtime.config.lanes.map((lane) => lane.id),
  });
});

server.on('error', (error) => {
  log('error', 'server error', { error: errorMessage(error) });
  process.exitCode = 1;
});

function shutdown(signal) {
  log('info', 'shutting down', { signal });
  fs.unwatchFile(configPath);
  fs.unwatchFile(secretsPath);
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 5000).unref();
}

process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
