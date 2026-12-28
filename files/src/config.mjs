import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const DEFAULT_PORT = 8787;
export const DEFAULT_PROVIDER_ID = 'autofailover';
export const DEFAULT_ALIAS = 'auto';

export function homeDir() {
  return os.homedir();
}

export function expandHome(value) {
  if (!value) return value;
  if (value === '~') return homeDir();
  if (value.startsWith('~/')) return path.join(homeDir(), value.slice(2));
  return value;
}

export function defaultConfigPath() {
  return path.join(homeDir(), '.config', 'opencode-autofailover', 'config.jsonc');
}

export function defaultSecretsPath(configPath = defaultConfigPath()) {
  return path.join(path.dirname(configPath), 'secrets.env');
}

export function defaultInstallDir() {
  return path.join(homeDir(), 'Library', 'Application Support', 'opencode-autofailover');
}

export function defaultOpenCodeConfigPath() {
  const dir = path.join(homeDir(), '.config', 'opencode');
  const jsonc = path.join(dir, 'opencode.jsonc');
  const json = path.join(dir, 'opencode.json');
  if (fs.existsSync(jsonc)) return jsonc;
  if (fs.existsSync(json)) return json;
  return jsonc;
}

export function stripJsonc(input) {
  let out = '';
  let inString = false;
  let quote = '';
  let escaped = false;
  let inLineComment = false;
  let inBlockComment = false;

  for (let i = 0; i < input.length; i += 1) {
    const ch = input[i];
    const next = input[i + 1];

    if (inLineComment) {
      if (ch === '\n' || ch === '\r') {
        inLineComment = false;
        out += ch;
      }
      continue;
    }

    if (inBlockComment) {
      if (ch === '*' && next === '/') {
        inBlockComment = false;
        i += 1;
      } else if (ch === '\n' || ch === '\r') {
        out += ch;
      }
      continue;
    }

    if (inString) {
      out += ch;
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === quote) {
        inString = false;
        quote = '';
      }
      continue;
    }

    if (ch === '"' || ch === "'") {
      inString = true;
      quote = ch;
      out += ch;
      continue;
    }

    if (ch === '/' && next === '/') {
      inLineComment = true;
      i += 1;
      continue;
    }

    if (ch === '/' && next === '*') {
      inBlockComment = true;
      i += 1;
      continue;
    }

    out += ch;
  }

  return out.replace(/,\s*([}\]])/g, '$1');
}

export function parseJsonc(text, file = 'JSONC') {
  try {
    return JSON.parse(stripJsonc(text));
  } catch (error) {
    const suffix = error instanceof Error ? error.message : String(error);
    throw new Error(`${file}: invalid JSON/JSONC: ${suffix}`);
  }
}

export function readJsoncFile(file) {
  return parseJsonc(fs.readFileSync(file, 'utf8'), file);
}

export function writeJsonAtomic(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.tmp-${process.pid}`;
  fs.writeFileSync(tmp, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600 });
  fs.renameSync(tmp, file);
}

export function parseEnvFile(file) {
  if (!file || !fs.existsSync(file)) return {};
  const result = {};
  const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);

  for (const rawLine of lines) {
    let line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    if (line.startsWith('export ')) line = line.slice(7).trimStart();
    const eq = line.indexOf('=');
    if (eq <= 0) continue;
    const key = line.slice(0, eq).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) continue;
    let value = line.slice(eq + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    result[key] = value;
  }

  return result;
}

export function loadEnvFile(file, { override = false } = {}) {
  const values = parseEnvFile(file);
  for (const [key, value] of Object.entries(values)) {
    if (override || process.env[key] === undefined) process.env[key] = value;
  }
  return values;
}

function isPlainObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export function deepMerge(base, override) {
  if (!isPlainObject(base) || !isPlainObject(override)) return override === undefined ? base : override;
  const result = { ...base };
  for (const [key, value] of Object.entries(override)) {
    if (isPlainObject(value) && isPlainObject(result[key])) result[key] = deepMerge(result[key], value);
    else result[key] = value;
  }
  return result;
}

export const DEFAULT_CONFIG = {
  listen: {
    host: '127.0.0.1',
    port: DEFAULT_PORT,
  },
  localApiKey: 'local',
  requestTimeoutMs: 15 * 60 * 1000,
  maxRequestBytes: 64 * 1024 * 1024,
  cooldownMs: 60 * 1000,
  rateLimitCooldownMs: 5 * 60 * 1000,
  authCooldownMs: 15 * 60 * 1000,
  networkCooldownMs: 15 * 1000,
  retryStatuses: [401, 402, 403, 404, 408, 409, 422, 425, 429, 500, 502, 503, 504],
  retryErrorPatterns: [
    'rate.?limit',
    'too many requests',
    'insufficient.?quota',
    'quota',
    'resource.?exhausted',
    'overloaded',
    'capacity',
    'temporarily unavailable',
    'model.?not.?found',
    'does not exist',
  ],
  exposedModels: {
    auto: 'Automatic failover',
    'auto-fast': 'Automatic failover - fast',
    'auto-strong': 'Automatic failover - strong',
  },
  lanes: [],
};

export function normalizeConfig(raw = {}) {
  const config = deepMerge(DEFAULT_CONFIG, raw);
  config.listen = deepMerge(DEFAULT_CONFIG.listen, raw.listen || {});
  config.listen.host = String(config.listen.host || '127.0.0.1');
  config.listen.port = Number(config.listen.port || DEFAULT_PORT);
  config.requestTimeoutMs = Number(config.requestTimeoutMs || DEFAULT_CONFIG.requestTimeoutMs);
  config.maxRequestBytes = Number(config.maxRequestBytes || DEFAULT_CONFIG.maxRequestBytes);
  config.cooldownMs = Number(config.cooldownMs || DEFAULT_CONFIG.cooldownMs);
  config.rateLimitCooldownMs = Number(config.rateLimitCooldownMs || DEFAULT_CONFIG.rateLimitCooldownMs);
  config.authCooldownMs = Number(config.authCooldownMs || DEFAULT_CONFIG.authCooldownMs);
  config.networkCooldownMs = Number(config.networkCooldownMs || DEFAULT_CONFIG.networkCooldownMs);
  config.retryStatuses = Array.isArray(config.retryStatuses)
    ? config.retryStatuses.map(Number).filter(Number.isFinite)
    : [...DEFAULT_CONFIG.retryStatuses];
  config.retryErrorPatterns = Array.isArray(config.retryErrorPatterns)
    ? config.retryErrorPatterns.map(String)
    : [...DEFAULT_CONFIG.retryErrorPatterns];
  config.exposedModels = isPlainObject(raw.exposedModels)
    ? Object.fromEntries(Object.entries(raw.exposedModels).map(([key, value]) => [String(key), String(value)]))
    : { ...DEFAULT_CONFIG.exposedModels };
  config.lanes = Array.isArray(config.lanes) ? config.lanes.map(normalizeLane).filter(Boolean) : [];
  return config;
}

function normalizeLane(lane, index) {
  if (!isPlainObject(lane) || !lane.baseURL) return null;
  const normalized = { ...lane };
  normalized.id = String(lane.id || `lane-${index + 1}`);
  normalized.baseURL = String(lane.baseURL).replace(/\/+$/, '');
  normalized.enabled = lane.enabled !== false;
  normalized.requiresKey = lane.requiresKey !== false;
  if (lane.models && isPlainObject(lane.models)) {
    normalized.models = Object.fromEntries(Object.entries(lane.models).map(([key, value]) => [String(key), String(value)]));
  } else if (lane.modelMap && isPlainObject(lane.modelMap)) {
    normalized.models = Object.fromEntries(Object.entries(lane.modelMap).map(([key, value]) => [String(key), String(value)]));
  } else {
    normalized.models = undefined;
  }
  normalized.headers = isPlainObject(lane.headers) ? lane.headers : {};
  return normalized;
}

export function interpolateEnv(value, env = process.env) {
  if (typeof value !== 'string') return value;
  return value.replace(/\{env:([A-Za-z_][A-Za-z0-9_]*)\}/g, (_, name) => env[name] || '');
}

export function laneApiKey(lane) {
  if (lane.apiKey !== undefined) return interpolateEnv(String(lane.apiKey));
  if (lane.apiKeyEnv) return process.env[String(lane.apiKeyEnv)] || '';
  return '';
}

export function loadRuntimeConfig(configPath = defaultConfigPath(), secretsPath = defaultSecretsPath(configPath)) {
  const expandedConfigPath = expandHome(configPath);
  const expandedSecretsPath = expandHome(secretsPath);
  const secrets = loadEnvFile(expandedSecretsPath);
  const raw = fs.existsSync(expandedConfigPath) ? readJsoncFile(expandedConfigPath) : {};
  const config = normalizeConfig(raw);
  return {
    path: expandedConfigPath,
    secretsPath: expandedSecretsPath,
    secrets,
    config,
  };
}
