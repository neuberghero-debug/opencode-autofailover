#!/usr/bin/env node
import path from 'node:path';
import {
  DEFAULT_ALIAS,
  DEFAULT_PORT,
  DEFAULT_PROVIDER_ID,
  defaultConfigPath,
  defaultOpenCodeConfigPath,
  expandHome,
  loadRuntimeConfig,
} from './config.mjs';
import { configureOpenCode, printOpenCodeSnippet } from './opencode-config.mjs';

function parseArgs(argv) {
  const positional = [];
  const flags = new Map();
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (!arg.startsWith('--')) {
      positional.push(arg);
      continue;
    }
    const key = arg.slice(2);
    const next = argv[i + 1];
    if (next && !next.startsWith('--')) {
      flags.set(key, next);
      i += 1;
    } else {
      flags.set(key, true);
    }
  }
  return { positional, flags };
}

function usage() {
  console.log(`opencode-autofailover

Commands:
  serve [--config PATH]                  Run the local failover proxy
  status [--url http://127.0.0.1:8787]   Show proxy and lane health
  configure-opencode [options]           Merge the local provider into OpenCode config
  snippet                                Print an OpenCode config snippet
  paths                                  Show default config paths

configure-opencode options:
  --file PATH                            OpenCode config file (default: ~/.config/opencode/opencode.jsonc)
  --url URL                              Proxy base URL (default: http://127.0.0.1:${DEFAULT_PORT}/v1)
  --key KEY                              Local proxy key OpenCode sends (default: local)
  --provider ID                          OpenCode provider ID (default: ${DEFAULT_PROVIDER_ID})
  --alias MODEL                          Default model alias (default: ${DEFAULT_ALIAS})
  --no-default                           Do not change OpenCode's default model

Examples:
  opencode-autofailover serve
  opencode-autofailover status
  opencode-autofailover configure-opencode
`);
}

function flagValue(flags, name, fallback) {
  const value = flags.get(name);
  return value === undefined || value === true ? fallback : value;
}

async function status(flags) {
  const url = flagValue(flags, 'url', `http://127.0.0.1:${DEFAULT_PORT}`);
  const key = flagValue(flags, 'key', process.env.OPENCODE_AUTOFAILOVER_KEY || 'local');
  const response = await fetch(`${url.replace(/\/+$/, '')}/status`, {
    headers: { authorization: `Bearer ${key}` },
  });
  const text = await response.text();
  if (!response.ok) throw new Error(`status failed (${response.status}): ${text}`);
  console.log(JSON.stringify(JSON.parse(text), null, 2));
}

function exposedModelsFromConfig(configPath) {
  const runtime = loadRuntimeConfig(configPath);
  return runtime.config.exposedModels;
}

async function main() {
  const { positional, flags } = parseArgs(process.argv.slice(2));
  const command = positional[0] || 'help';

  if (command === 'serve') {
    await import('./server.mjs');
    return;
  }

  if (command === 'status') {
    await status(flags);
    return;
  }

  if (command === 'configure-opencode') {
    const configPath = expandHome(flagValue(flags, 'proxy-config', defaultConfigPath()));
    const result = configureOpenCode({
      file: expandHome(flagValue(flags, 'file', defaultOpenCodeConfigPath())),
      providerId: flagValue(flags, 'provider', DEFAULT_PROVIDER_ID),
      baseURL: flagValue(flags, 'url', `http://127.0.0.1:${DEFAULT_PORT}/v1`),
      apiKey: flagValue(flags, 'key', 'local'),
      defaultAlias: flagValue(flags, 'alias', DEFAULT_ALIAS),
      setDefault: !flags.has('no-default'),
      models: exposedModelsFromConfig(configPath),
    });
    console.log(JSON.stringify(result, null, 2));
    return;
  }

  if (command === 'snippet') {
    const models = exposedModelsFromConfig(expandHome(flagValue(flags, 'proxy-config', defaultConfigPath())));
    console.log(JSON.stringify(printOpenCodeSnippet({
      providerId: flagValue(flags, 'provider', DEFAULT_PROVIDER_ID),
      baseURL: flagValue(flags, 'url', `http://127.0.0.1:${DEFAULT_PORT}/v1`),
      apiKey: flagValue(flags, 'key', 'local'),
      defaultAlias: flagValue(flags, 'alias', DEFAULT_ALIAS),
      models,
    }), null, 2));
    return;
  }

  if (command === 'paths') {
    console.log(JSON.stringify({
      proxyConfig: defaultConfigPath(),
      proxySecrets: path.join(path.dirname(defaultConfigPath()), 'secrets.env'),
      opencodeConfig: defaultOpenCodeConfigPath(),
      installDir: path.join(process.env.HOME || '~', 'Library', 'Application Support', 'opencode-autofailover'),
      launchAgent: path.join(process.env.HOME || '~', 'Library', 'LaunchAgents', 'ai.opencode.autofailover.plist'),
    }, null, 2));
    return;
  }

  usage();
  if (command !== 'help' && command !== '--help' && command !== '-h') process.exitCode = 1;
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exit(1);
});
