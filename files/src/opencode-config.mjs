import fs from 'node:fs';
import path from 'node:path';
import {
  DEFAULT_ALIAS,
  DEFAULT_PORT,
  DEFAULT_PROVIDER_ID,
  defaultOpenCodeConfigPath,
  parseJsonc,
  writeJsonAtomic,
} from './config.mjs';

function backupPath(file) {
  const stamp = new Date().toISOString().replace(/[-:]/g, '').replace(/\..+$/, '').replace('T', '-');
  return `${file}.backup-${stamp}`;
}

export function providerConfig({ baseURL = `http://127.0.0.1:${DEFAULT_PORT}/v1`, apiKey = 'local', models = {} } = {}) {
  const modelEntries = Object.keys(models).length > 0
    ? models
    : { [DEFAULT_ALIAS]: { name: 'Automatic failover' } };

  return {
    name: 'Auto Failover',
    env: ['OPENCODE_AUTOFAILOVER_KEY'],
    package: '@opencode/ai/providers/openai-compatible',
    settings: {
      baseURL,
      apiKey,
      headerTimeout: 600000,
      chunkTimeout: false,
    },
    models: Object.fromEntries(
      Object.entries(modelEntries).map(([id, description]) => [
        id,
        typeof description === 'string' ? { name: description } : description,
      ]),
    ),
    discovery: { format: 'openai' },
  };
}

export function configureOpenCode({
  file = defaultOpenCodeConfigPath(),
  providerId = DEFAULT_PROVIDER_ID,
  baseURL = `http://127.0.0.1:${DEFAULT_PORT}/v1`,
  apiKey = 'local',
  defaultAlias = DEFAULT_ALIAS,
  setDefault = true,
  models,
} = {}) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });

  let config = {};
  let existed = fs.existsSync(file);
  if (existed) config = parseJsonc(fs.readFileSync(file, 'utf8'), file);
  if (!config || typeof config !== 'object' || Array.isArray(config)) {
    throw new Error(`${file}: expected a top-level object`);
  }

  const next = { ...config };
  next.$schema = next.$schema || 'https://opencode.ai/config.json';
  next.providers = next.providers && typeof next.providers === 'object' && !Array.isArray(next.providers)
    ? { ...next.providers }
    : {};
  next.providers[providerId] = providerConfig({ baseURL, apiKey, models });
  if (setDefault || !next.model) next.model = `${providerId}/${defaultAlias}`;

  let backup = null;
  if (existed) {
    backup = backupPath(file);
    fs.copyFileSync(file, backup);
  }
  writeJsonAtomic(file, next);
  return { file, backup, existed, model: next.model, providerId };
}

export function printOpenCodeSnippet({
  providerId = DEFAULT_PROVIDER_ID,
  baseURL = `http://127.0.0.1:${DEFAULT_PORT}/v1`,
  apiKey = 'local',
  defaultAlias = DEFAULT_ALIAS,
  models,
} = {}) {
  return {
    $schema: 'https://opencode.ai/config.json',
    model: `${providerId}/${defaultAlias}`,
    providers: {
      [providerId]: providerConfig({ baseURL, apiKey, models }),
    },
  };
}
