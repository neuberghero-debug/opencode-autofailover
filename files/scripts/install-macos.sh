#!/usr/bin/env bash
set -euo pipefail

LABEL="ai.opencode.autofailover"
ROOT="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX="$HOME/Library/Application Support/opencode-autofailover"
CONFIG_DIR="$HOME/.config/opencode-autofailover"
PORT="8787"
PROVIDER_ID="autofailover"
DEFAULT_ALIAS="auto"
LOCAL_KEY="local"
INSTALL_LAUNCHD=1
CONFIGURE_OPENCODE=1
SET_DEFAULT=1

usage() {
  cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  --prefix DIR          Install dir (default: ~/Library/Application Support/opencode-autofailover)
  --config-dir DIR      Config dir (default: ~/.config/opencode-autofailover)
  --port PORT           Local port (default: 8787)
  --provider-id ID      OpenCode provider ID (default: autofailover)
  --alias ALIAS         Default OpenCode model alias (default: auto)
  --local-key KEY       Key OpenCode sends to the local proxy (default: local)
  --no-launchd          Do not install/start the LaunchAgent
  --no-opencode-config  Do not merge the provider into OpenCode config
  --no-default          Do not change OpenCode's default model
  -h, --help            Show this help

Provider secrets are read from the current environment when available:
  OPENAI_API_KEY, OPENROUTER_API_KEY, GEMINI_API_KEY
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --config-dir) CONFIG_DIR="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --provider-id) PROVIDER_ID="$2"; shift 2 ;;
    --alias) DEFAULT_ALIAS="$2"; shift 2 ;;
    --local-key) LOCAL_KEY="$2"; shift 2 ;;
    --no-launchd) INSTALL_LAUNCHD=0; shift ;;
    --no-opencode-config) CONFIGURE_OPENCODE=0; shift ;;
    --no-default) SET_DEFAULT=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done


xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This installer is for macOS only." >&2
  exit 1
fi

NODE_BIN="$(command -v node || true)"
if [[ -z "$NODE_BIN" ]]; then
  echo "Node.js >= 22.5 is required. Install it first, e.g. 'brew install node'." >&2
  exit 1
fi
if ! "$NODE_BIN" -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=5)?0:1)'; then
  echo "Node.js >= 22.5 is required; found $("$NODE_BIN" --version)." >&2
  exit 1
fi

CONFIG_FILE="$CONFIG_DIR/config.jsonc"
SECRETS_FILE="$CONFIG_DIR/secrets.env"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG_DIR="$PREFIX/logs"

install -d -m 700 "$PREFIX" "$PREFIX/src" "$PREFIX/bin" "$LOG_DIR" "$CONFIG_DIR" "$HOME/.local/bin" "$HOME/Library/LaunchAgents"
install -m 600 "$ROOT"/src/*.mjs "$PREFIX/src/"
install -m 600 "$ROOT/config.example.jsonc" "$PREFIX/config.example.jsonc"
install -m 600 "$ROOT/package.json" "$PREFIX/package.json"
install -m 700 "$ROOT/bin/opencode-autofailover" "$PREFIX/bin/opencode-autofailover"

cat > "$HOME/.local/bin/opencode-autofailover" <<SHIM
#!/usr/bin/env sh
exec "$NODE_BIN" "$PREFIX/src/cli.mjs" "\$@"
SHIM
chmod 700 "$HOME/.local/bin/opencode-autofailover"

if [[ ! -f "$CONFIG_FILE" ]]; then
  install -m 600 "$ROOT/config.example.jsonc" "$CONFIG_FILE"
  echo "Created $CONFIG_FILE"
fi

if [[ ! -f "$SECRETS_FILE" ]]; then
  umask 077
  {
    echo "# Provider keys loaded by opencode-autofailover. This file is hot-reloaded."
    [[ -n "${OPENAI_API_KEY:-}" ]] && printf 'OPENAI_API_KEY=%s\n' "$OPENAI_API_KEY"
    [[ -n "${OPENROUTER_API_KEY:-}" ]] && printf 'OPENROUTER_API_KEY=%s\n' "$OPENROUTER_API_KEY"
    [[ -n "${GEMINI_API_KEY:-}" ]] && printf 'GEMINI_API_KEY=%s\n' "$GEMINI_API_KEY"
    printf 'OPENCODE_AUTOFAILOVER_KEY=%s\n' "$LOCAL_KEY"
  } > "$SECRETS_FILE"
  chmod 600 "$SECRETS_FILE"
  echo "Created $SECRETS_FILE"
fi

if [[ "$CONFIGURE_OPENCODE" -eq 1 ]]; then
  args=(configure-opencode --url "http://127.0.0.1:$PORT/v1" --key "$LOCAL_KEY" --provider "$PROVIDER_ID" --alias "$DEFAULT_ALIAS" --proxy-config "$CONFIG_FILE")
  if [[ "$SET_DEFAULT" -eq 0 ]]; then args+=(--no-default); fi
  if ! "$NODE_BIN" "$PREFIX/src/cli.mjs" "${args[@]}"; then
    "$NODE_BIN" "$PREFIX/src/cli.mjs" snippet --url "http://127.0.0.1:$PORT/v1" --key "$LOCAL_KEY" --provider "$PROVIDER_ID" --alias "$DEFAULT_ALIAS" --proxy-config "$CONFIG_FILE" > "$CONFIG_DIR/opencode-snippet.json"
    echo "Could not merge OpenCode config automatically. Snippet written to $CONFIG_DIR/opencode-snippet.json" >&2
  fi
fi

if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [[ "$PORT" -lt 1 ]] || [[ "$PORT" -gt 65535 ]]; then
  echo "Invalid port: $PORT" >&2
  exit 2
fi

if [[ "$INSTALL_LAUNCHD" -eq 1 ]]; then
  NODE_XML="$(xml_escape "$NODE_BIN")"
  PREFIX_XML="$(xml_escape "$PREFIX")"
  CONFIG_XML="$(xml_escape "$CONFIG_FILE")"
  SECRETS_XML="$(xml_escape "$SECRETS_FILE")"
  LOG_XML="$(xml_escape "$LOG_DIR")"
  cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$NODE_XML</string>
    <string>$PREFIX_XML/src/server.mjs</string>
    <string>--config</string><string>$CONFIG_XML</string>
    <string>--secrets</string><string>$SECRETS_XML</string>
  </array>
  <key>WorkingDirectory</key><string>$PREFIX_XML</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOG_XML/stdout.log</string>
  <key>StandardErrorPath</key><string>$LOG_XML/stderr.log</string>
</dict>
</plist>
PLIST
  chmod 600 "$PLIST"
  launchctl bootout "gui/$UID/$LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$UID" "$PLIST"
  launchctl kickstart -k "gui/$UID/$LABEL"

  healthy=0
  for _ in $(seq 1 40); do
    if curl -fsS "http://127.0.0.1:$PORT/healthz" >/dev/null 2>&1; then healthy=1; break; fi
    sleep 0.25
  done
  if [[ "$healthy" -ne 1 ]]; then
    echo "Warning: the service did not answer on port $PORT yet. Check $LOG_DIR/stderr.log" >&2
  fi
fi

cat <<DONE

Installed opencode-autofailover.

Local endpoint:  http://127.0.0.1:$PORT/v1
OpenCode model:  $PROVIDER_ID/$DEFAULT_ALIAS
Proxy config:    $CONFIG_FILE
Provider keys:   $SECRETS_FILE
Logs:            $LOG_DIR
LaunchAgent:     $PLIST

Useful commands:
  ~/.local/bin/opencode-autofailover status
  launchctl kickstart -k gui/$UID/$LABEL
  tail -f "$LOG_DIR/stderr.log"

The proxy and config/secrets hot-reload. OpenCode keeps using the fixed local endpoint, so no OpenCode restart is needed when a lane fails over.
DONE
