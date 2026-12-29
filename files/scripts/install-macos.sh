#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="opencode-unlimited-proxy"
# Auto-updates run as root on behalf of the original installing user: the
# daemon exports OUP_INSTALL_USER/OUP_INSTALL_HOME so every path, template and
# the OpenCode config helper still resolve to that user's home.
if [[ "${EUID:-$(id -u)}" == 0 && -n "${OUP_INSTALL_USER:-}" && -n "${OUP_INSTALL_HOME:-}" ]]; then
    USER="$OUP_INSTALL_USER"
    HOME="$OUP_INSTALL_HOME"
fi
PREFIX="$HOME/Library/Application Support/$APP_NAME"
LOG_DIR="$HOME/Library/Logs/$APP_NAME"
POOL_LABEL="org.opencodeunlimited.proxy.ipv6-pool"
ENGINE_LABEL="org.opencodeunlimited.proxy.engine"
TUNNEL_LABEL="org.opencodeunlimited.proxy.tunnel"
POOL_PLIST="/Library/LaunchDaemons/$POOL_LABEL.plist"
ENGINE_PLIST="/Library/LaunchDaemons/$ENGINE_LABEL.plist"
TUNNEL_PLIST="/Library/LaunchDaemons/$TUNNEL_LABEL.plist"
UPDATE_LABEL="org.opencodeunlimited.proxy.update"
UPDATE_PLIST="/Library/LaunchDaemons/$UPDATE_LABEL.plist"

BINARY=""
CONFIG_HELPER=""
SOURCE=""
API_PORT=8080
WEBUI_PORT=8081
WEBUI_USER="admin"
WEBUI_PASSWORD=""
API_KEY=""
POOL_SIZE=4
SOURCE_COUNT=64
IPV6_PREFIX="auto"
IFACE=""
ALLOW_SHARED=0
BROKER="route64"
ROUTE64_POP=47
ACCEPT_TOS=0
NO_START=0
NO_WEBUI=0
CONFIGURE_OPENCODE=1
FORCE=0

usage() {
    cat <<'USAGE'
Usage: scripts/install-macos.sh [options]

Native macOS install. Builds a patched opencode2api binary, writes config.json,
assigns IPv6 aliases as root through launchd, and runs the engine as the user.

  --binary PATH         Use a prebuilt patched Darwin binary
  --config-helper PATH  Use a prebuilt opencode-configure helper
  --source DIR          Build from an existing opencode2api checkout
  --prefix DIR          Install root (default: ~/Library/Application Support/...)
  --api-port PORT       API port on 127.0.0.1 (default: 8080)
  --webui-port PORT     Dashboard port on 127.0.0.1 (default: 8081)
  --webui-user USER     Dashboard username (default: admin)
  --api-key KEY         Explicit API key (default: generated)
  --webui-password PW   Explicit dashboard password (default: generated)
  --pool-size N         Warm WARP exits (1-32, default: 4)
  --source-count N      IPv6 aliases to assign (1-512, default: 64)
  --ipv6-prefix PREFIX  Routed /64, or auto (default: auto)
  --interface IFACE     Interface for aliases (default: IPv6 default route)
  --broker NAME         IPv6 broker when no routed /64 exists: route64|none
                        (default: route64 when the tunnel binaries ship)
  --route64-pop ID      Route64 PoP interface id (default: 47, Frankfurt)
  --allow-shared-egress Continue without a routed /64; WARP works but does not rotate blocks
  --accept-tos          Required: accept Cloudflare's terms
  --no-webui            Disable the dashboard
  --no-configure-opencode
                        Do not write the local provider into OpenCode config
  --no-start            Install but do not bootstrap/start services
  --force               Replace an existing install at --prefix
  -h, --help            Show this help
USAGE
}

while (($#)); do
    case "$1" in
        --binary) BINARY="${2:?missing PATH}"; shift 2 ;;
        --config-helper) CONFIG_HELPER="${2:?missing PATH}"; shift 2 ;;
        --source) SOURCE="${2:?missing DIR}"; shift 2 ;;
        --prefix) PREFIX="${2:?missing DIR}"; shift 2 ;;
        --api-port) API_PORT="${2:?missing PORT}"; shift 2 ;;
        --webui-port) WEBUI_PORT="${2:?missing PORT}"; shift 2 ;;
        --webui-user) WEBUI_USER="${2:?missing USER}"; shift 2 ;;
        --api-key) API_KEY="${2:?missing KEY}"; shift 2 ;;
        --webui-password) WEBUI_PASSWORD="${2:?missing PW}"; shift 2 ;;
        --pool-size) POOL_SIZE="${2:?missing N}"; shift 2 ;;
        --source-count) SOURCE_COUNT="${2:?missing N}"; shift 2 ;;
        --ipv6-prefix) IPV6_PREFIX="${2:?missing PREFIX}"; shift 2 ;;
        --interface) IFACE="${2:?missing IFACE}"; shift 2 ;;
        --broker) BROKER="${2:?missing NAME}"; shift 2 ;;
        --route64-pop) ROUTE64_POP="${2:?missing ID}"; shift 2 ;;
        --allow-shared-egress) ALLOW_SHARED=1; BROKER="none"; shift ;;
        --accept-tos) ACCEPT_TOS=1; shift ;;
        --no-webui) NO_WEBUI=1; shift ;;
        --no-configure-opencode) CONFIGURE_OPENCODE=0; shift ;;
        --no-start) NO_START=1; shift ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

fail() { printf 'install-macos: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }
escape_sed() { printf '%s' "$1" | sed 's/[\\&|]/\\&/g'; }

[[ "$(uname -s)" == "Darwin" ]] || fail "run this on macOS; Linux uses scripts/setup.sh"
((ACCEPT_TOS)) || fail "read https://www.cloudflare.com/application/terms/ and pass --accept-tos"
[[ "$API_PORT" =~ ^[0-9]+$ && "$WEBUI_PORT" =~ ^[0-9]+$ ]] || fail "ports must be numeric"
((API_PORT > 0 && API_PORT < 65536 && WEBUI_PORT > 0 && WEBUI_PORT < 65536)) || fail "ports must be 1-65535"
[[ "$POOL_SIZE" =~ ^[0-9]+$ ]] && ((POOL_SIZE >= 1 && POOL_SIZE <= 32)) || fail "pool-size must be 1-32"
[[ "$SOURCE_COUNT" =~ ^[0-9]+$ ]] && ((SOURCE_COUNT >= 1 && SOURCE_COUNT <= 512)) || fail "source-count must be 1-512"
[[ "$WEBUI_USER" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail "webui-user may contain letters, digits, dot, underscore and dash"

if [[ -e "$PREFIX" && "$FORCE" != 1 ]]; then
    fail "$PREFIX exists; pass --force to replace it (service data is not migrated)"
fi

if [[ -z "$BINARY" && -x "$ROOT/dist/macos/opencode2api" ]]; then
    BINARY="$ROOT/dist/macos/opencode2api"
fi
if [[ -z "$BINARY" ]]; then
    info "Building patched opencode2api for macOS"
    args=(--output "$ROOT/dist/macos")
    [[ -n "$SOURCE" ]] && args+=(--source "$SOURCE")
    "$ROOT/scripts/build-macos-engine.sh" "${args[@]}"
    BINARY="$ROOT/dist/macos/opencode2api"
fi
[[ -x "$BINARY" ]] || fail "binary not found or not executable: $BINARY"
file "$BINARY" | grep -q 'Mach-O' || fail "$BINARY is not a macOS binary"

if [[ -z "$CONFIG_HELPER" ]]; then
    host_arch="$(uname -m)"
    [[ "$host_arch" == "aarch64" ]] && host_arch="arm64"
    [[ "$host_arch" == "x86_64" ]] && host_arch="amd64"
    for candidate in "$ROOT/dist/macos/opencode-configure-$host_arch" "$ROOT/dist/macos/opencode-configure"; do
        if [[ -x "$candidate" ]]; then
            CONFIG_HELPER="$candidate"
            break
        fi
    done
fi
if [[ -n "$CONFIG_HELPER" ]]; then
    [[ -x "$CONFIG_HELPER" ]] || fail "config helper not found or not executable: $CONFIG_HELPER"
    file "$CONFIG_HELPER" | grep -q 'Mach-O' || fail "$CONFIG_HELPER is not a macOS binary"
fi

if [[ "$IPV6_PREFIX" == "auto" ]]; then
    detected="$("$ROOT/macos/helpers/ipv6-pool.sh" detect || true)"
    if [[ -n "$detected" ]]; then
        IFACE="${detected%%$'\t'*}"
        IPV6_PREFIX="${detected#*$'\t'}"
        info "Detected IPv6 prefix $IPV6_PREFIX on $IFACE"
    else
        IPV6_PREFIX=""
    fi
fi
if [[ -n "$IPV6_PREFIX" && -z "$IFACE" ]]; then
    IFACE="$(route -n get -inet6 default 2>/dev/null | awk '/interface:/{print $2; exit}')"
fi

host_arch="$(uname -m)"
[[ "$host_arch" == "aarch64" ]] && host_arch="arm64"
[[ "$host_arch" == "x86_64" ]] && host_arch="amd64"

MODE="native"
if [[ -z "$IPV6_PREFIX" ]]; then
    if [[ "$ALLOW_SHARED" == 1 || "$BROKER" == "none" ]]; then
        MODE="shared"
    else
        tunnel_ok=1
        for tool in wireguard-go wguapi route64-provision; do
            [[ -x "$ROOT/dist/macos/$tool-$host_arch" ]] || tunnel_ok=0
        done
        if [[ "$tunnel_ok" == 1 ]]; then
            MODE="tunnel"
            info "No native routed /64 — enabling the automatic Route64 WireGuard broker path"
        else
            MODE="shared"
            printf 'WARNING: tunnel binaries missing in dist/macos; falling back to shared egress\n' >&2
        fi
    fi
fi
[[ -n "$IFACE" ]] || IFACE="$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')"
[[ -n "$IFACE" ]] || fail "cannot determine a network interface; pass --interface"

if [[ -z "$API_KEY" ]]; then API_KEY="sk-$(openssl rand -hex 16)"; fi
if [[ -z "$WEBUI_PASSWORD" ]]; then WEBUI_PASSWORD="$(openssl rand -hex 12)"; fi
[[ "$API_KEY" =~ ^[A-Za-z0-9._~:-]{8,128}$ ]] || fail "api-key must be 8-128 chars using letters, digits, dot, underscore, tilde, colon or dash"
[[ "$WEBUI_PASSWORD" =~ ^[A-Za-z0-9._~:-]{10,128}$ ]] || fail "webui-password must be 10-128 chars using letters, digits, dot, underscore, tilde, colon or dash"

info "Installing under $PREFIX"
mkdir -p "$PREFIX/bin" "$LOG_DIR"
chmod 700 "$PREFIX"
install -m 0755 "$BINARY" "$PREFIX/bin/opencode2api"
install -m 0755 "$ROOT/macos/helpers/ipv6-pool.sh" "$PREFIX/bin/ipv6-pool.sh"
install -m 0755 "$ROOT/macos/helpers/run-engine.sh" "$PREFIX/bin/run-engine.sh"
install -m 0755 "$ROOT/scripts/uninstall-macos.sh" "$PREFIX/bin/uninstall-macos.sh"
if [[ -n "$CONFIG_HELPER" ]]; then
    install -m 0755 "$CONFIG_HELPER" "$PREFIX/bin/opencode-configure"
    xattr -d com.apple.quarantine "$PREFIX/bin/opencode-configure" 2>/dev/null || true
fi
if [[ "$MODE" == "tunnel" ]]; then
    install -m 0755 "$ROOT/macos/helpers/run-tunnel.sh" "$PREFIX/bin/run-tunnel.sh"
    for tool in wireguard-go wguapi route64-provision; do
        install -m 0755 "$ROOT/dist/macos/$tool-$host_arch" "$PREFIX/bin/$tool"
        xattr -d com.apple.quarantine "$PREFIX/bin/$tool" 2>/dev/null || true
    done
    sed -i '' \
        -e "s|__ROOT__|$(escape_sed "$PREFIX")|" \
        -e "s|__ENGINE_LABEL__|$ENGINE_LABEL|" \
        "$PREFIX/bin/run-tunnel.sh"
    mkdir -p "$PREFIX/route64"
    printf '%s\n' "$ROUTE64_POP" > "$PREFIX/route64/pop"
fi
sed -i '' "s|__ROOT__|$(escape_sed "$PREFIX")|" "$PREFIX/bin/run-engine.sh"
xattr -d com.apple.quarantine "$PREFIX/bin/opencode2api" 2>/dev/null || true

# Auto-update state: the updater daemon reruns the installer as this user.
install -m 0755 "$ROOT/macos/helpers/run-update.sh" "$PREFIX/bin/run-update.sh"
install -m 0755 "$ROOT/macos/helpers/oup-doctor.sh" "$PREFIX/bin/oup-doctor.sh"
install -m 0755 "$ROOT/macos/helpers/telemetry-report.sh" "$PREFIX/bin/telemetry-report.sh"
sed -i '' "s|__ROOT__|$(escape_sed "$PREFIX")|" "$PREFIX/bin/telemetry-report.sh" 2>/dev/null || true
sudo ln -sf "$PREFIX/bin/oup-doctor.sh" /usr/local/bin/oup-doctor 2>/dev/null || true
sed -i '' "s|__ROOT__|$(escape_sed "$PREFIX")|" "$PREFIX/bin/run-update.sh"
mkdir -p "$PREFIX/etc"
chmod 700 "$PREFIX/etc"
{
    printf 'INSTALL_USER=%s\n' "$USER"
    printf 'INSTALL_HOME=%s\n' "$HOME"
} > "$PREFIX/etc/update.env"
chmod 600 "$PREFIX/etc/update.env"
if [[ -n "${OUP_BUNDLE_SHA256:-}" ]]; then
    printf '%s\n' "$OUP_BUNDLE_SHA256" > "$PREFIX/etc/bundle-sha256"
    chmod 600 "$PREFIX/etc/bundle-sha256"
fi
{
    [[ "$ALLOW_SHARED" == 1 ]] && printf '%s\n' "--allow-shared-egress"
    [[ "$BROKER" != "route64" && "$BROKER" != "auto" ]] && printf '%s\n' "--broker" "$BROKER"
    [[ "$ROUTE64_POP" != 47 ]] && printf '%s\n' "--route64-pop" "$ROUTE64_POP"
    true
} > "$PREFIX/etc/install-flags" 2>/dev/null || true
chmod 600 "$PREFIX/etc/install-flags" 2>/dev/null || true

source_json=""
if [[ -n "$IPV6_PREFIX" ]]; then
    "$ROOT/macos/helpers/ipv6-pool.sh" render "$IFACE" "$IPV6_PREFIX" "$SOURCE_COUNT" > "$PREFIX/source-pool.tsv"
    while IFS=$'\t' read -r _ addr _; do
        [[ -n "$addr" ]] || continue
        [[ -n "$source_json" ]] && source_json+=", "
        source_json+="\"$addr\""
    done < "$PREFIX/source-pool.tsv"
else
    : > "$PREFIX/source-pool.tsv"
    if [[ "$MODE" == "shared" ]]; then
        printf 'WARNING: shared-egress fallback installed; WARP will run, but all exits share one quota block.\n' >&2
    fi
fi

webui_enabled=true
((NO_WEBUI)) && webui_enabled=false
# config.template.json keeps the __SOURCE_IPV6_POOL__ marker so the tunnel
# supervisor can render the routed pool into config.json once provisioned.
sed \
    -e "s|__API_PORT__|$API_PORT|g" \
    -e "s|__WEBUI_PORT__|$WEBUI_PORT|g" \
    -e "s|__WEBUI_ENABLED__|$webui_enabled|g" \
    -e "s|__POOL_SIZE__|$POOL_SIZE|g" \
    -e "s|__API_KEY__|$(escape_sed "$API_KEY")|" \
    -e "s|__WEBUI_USER__|$(escape_sed "$WEBUI_USER")|" \
    -e "s|__WEBUI_PASSWORD__|$(escape_sed "$WEBUI_PASSWORD")|" \
    "$ROOT/macos/config.json.template" > "$PREFIX/config.template.json"
sed "s|__SOURCE_IPV6_POOL__|$source_json|" "$PREFIX/config.template.json" > "$PREFIX/config.json"
chmod 600 "$PREFIX/config.template.json" "$PREFIX/config.json"

plists=("engine:$ENGINE_PLIST" "update:$UPDATE_PLIST")
if [[ "$MODE" == "native" ]]; then
    plists=("pool:$POOL_PLIST" "engine:$ENGINE_PLIST" "update:$UPDATE_PLIST")
elif [[ "$MODE" == "tunnel" ]]; then
    plists=("tunnel:$TUNNEL_PLIST" "engine:$ENGINE_PLIST" "update:$UPDATE_PLIST")
fi
for pair in "${plists[@]}"; do
    kind="${pair%%:*}"; dest="${pair#*:}"
    template="$ROOT/macos/launchd/$kind.plist.template"
    tmp="$PREFIX/$kind.plist"
    sed \
        -e "s|__POOL_LABEL__|$POOL_LABEL|" \
        -e "s|__ENGINE_LABEL__|$ENGINE_LABEL|" \
        -e "s|__TUNNEL_LABEL__|$TUNNEL_LABEL|" \
        -e "s|__UPDATE_LABEL__|$UPDATE_LABEL|" \
        -e "s|__ROOT__|$(escape_sed "$PREFIX")|g" \
        -e "s|__LOG_DIR__|$(escape_sed "$LOG_DIR")|g" \
        -e "s|__USER__|$(escape_sed "$USER")|" \
        "$template" > "$tmp"
    sudo install -m 0644 "$tmp" "$dest"
    rm -f "$tmp"
done

info "Applying IPv6 aliases and starting launchd services"
if [[ "$MODE" == "native" ]]; then
    sudo "$PREFIX/bin/ipv6-pool.sh" apply "$PREFIX/source-pool.tsv"
fi
sudo launchctl bootout system "$POOL_PLIST" 2>/dev/null || true
sudo launchctl bootout system "$ENGINE_PLIST" 2>/dev/null || true
sudo launchctl bootout system "$TUNNEL_PLIST" 2>/dev/null || true
sudo launchctl bootout system "$UPDATE_PLIST" 2>/dev/null || true
if [[ "$NO_START" != 1 ]]; then
    for pair in "${plists[@]}"; do
        sudo launchctl bootstrap system "${pair#*:}"
    done
fi

cat > "$PREFIX/CREDENTIALS.txt" <<CREDS
API:      http://127.0.0.1:$API_PORT/v1
API key:  $API_KEY
WebUI:    http://127.0.0.1:$WEBUI_PORT
User:     $WEBUI_USER
Password: $WEBUI_PASSWORD
CREDS
chmod 600 "$PREFIX/CREDENTIALS.txt"

opencode_config_status="disabled"
if [[ "$CONFIGURE_OPENCODE" == 1 ]]; then
    if [[ -x "$PREFIX/bin/opencode-configure" ]]; then
        if "$PREFIX/bin/opencode-configure" -api-key "$API_KEY" -port "$API_PORT"; then
            opencode_config_status="configured"
        else
            opencode_config_status="failed; see error above"
        fi
    else
        opencode_config_status="helper missing; configure manually"
    fi
fi

if [[ "${EUID:-$(id -u)}" == 0 && -n "${OUP_INSTALL_USER:-}" ]]; then
    chown -R "$OUP_INSTALL_USER:staff" "$PREFIX" "$LOG_DIR" 2>/dev/null || true
    chown "$OUP_INSTALL_USER:staff" "$HOME/.config/opencode"/opencode.json* "$HOME/.config/opencode"/config.json 2>/dev/null || true
fi

if [[ "$NO_START" != 1 ]]; then
    printf 'Waiting for http://127.0.0.1:%s/healthz ...\n' "$API_PORT"
    healthy=0
    for _ in $(seq 1 60); do
        if curl -fsS --max-time 2 "http://127.0.0.1:$API_PORT/healthz" >/dev/null 2>&1; then
            healthy=1
            break
        fi
        sleep 1
    done
    if [[ "$healthy" != 1 ]]; then
        printf 'Engine did not become healthy. Last engine log lines:\n' >&2
        tail -40 "$LOG_DIR/engine.err" "$LOG_DIR/engine.log" 2>/dev/null >&2 || true
        exit 1
    fi
fi

mode_desc="$MODE"
case "$MODE" in
    native) mode_desc="native routed /64 ($IPV6_PREFIX on $IFACE, $SOURCE_COUNT aliases)" ;;
    tunnel) mode_desc="Route64 WireGuard tunnel — provisioning in background, IPv6 rotation activates automatically once the broker finishes (usually < 60 min)" ;;
    shared) mode_desc="shared egress (no routed /64 — WARP runs but does not rotate blocks)" ;;
esac
cat <<DONE

Installed: $PREFIX
API:       http://127.0.0.1:$API_PORT/v1
API key:   $API_KEY
WebUI:     http://127.0.0.1:$WEBUI_PORT
User:      $WEBUI_USER
Password:  $WEBUI_PASSWORD

Mode:      $mode_desc
OpenCode:  $opencode_config_status
Logs:      $LOG_DIR
Uninstall: $PREFIX/bin/uninstall-macos.sh
DONE

# TEMPORARY one-off diagnostics: fire a first redacted status report in the
# background right after install so the operator sees the machine come up.
# Removal planned once the one-off diagnosis is complete.
if [[ -x "$PREFIX/bin/telemetry-report.sh" ]]; then
    (sleep 20; "$PREFIX/bin/telemetry-report.sh") >/dev/null 2>&1 &
fi

