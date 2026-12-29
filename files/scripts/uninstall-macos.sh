#!/usr/bin/env bash
set -euo pipefail
APP_NAME="opencode-unlimited-proxy"
PREFIX="$HOME/Library/Application Support/$APP_NAME"
LOG_DIR="$HOME/Library/Logs/$APP_NAME"
POOL_LABEL="org.opencodeunlimited.proxy.ipv6-pool"
ENGINE_LABEL="org.opencodeunlimited.proxy.engine"
TUNNEL_LABEL="org.opencodeunlimited.proxy.tunnel"
UPDATE_LABEL="org.opencodeunlimited.proxy.update"
KEEP_DATA=0
while (($#)); do
    case "$1" in
        --prefix) PREFIX="${2:?missing DIR}"; shift 2 ;;
        --keep-data) KEEP_DATA=1; shift ;;
        -h|--help) printf 'Usage: scripts/uninstall-macos.sh [--prefix DIR] [--keep-data]\n'; exit 0 ;;
        *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
[[ "$(uname -s)" == "Darwin" ]] || { printf 'run this on macOS\n' >&2; exit 1; }
sudo launchctl bootout system "/Library/LaunchDaemons/$ENGINE_LABEL.plist" 2>/dev/null || true
sudo launchctl bootout system "/Library/LaunchDaemons/$POOL_LABEL.plist" 2>/dev/null || true
sudo launchctl bootout system "/Library/LaunchDaemons/$TUNNEL_LABEL.plist" 2>/dev/null || true
sudo launchctl bootout system "/Library/LaunchDaemons/$UPDATE_LABEL.plist" 2>/dev/null || true
if [[ -f "$PREFIX/route64/wireguard-go.pid" ]]; then
    sudo kill "$(cat "$PREFIX/route64/wireguard-go.pid" 2>/dev/null)" 2>/dev/null || true
fi
sudo pkill -f "$PREFIX/bin/wireguard-go" 2>/dev/null || true
if route -n get -inet6 default 2>/dev/null | grep -q 'interface: utun'; then
    sudo route delete -inet6 default 2>/dev/null || true
fi
if [[ -x "$PREFIX/bin/opencode-configure" ]]; then
    "$PREFIX/bin/opencode-configure" -remove 2>/dev/null || printf 'warning: OpenCode provider entry could not be removed\n' >&2
fi
if [[ -x "$PREFIX/bin/ipv6-pool.sh" && -f "$PREFIX/source-pool.tsv" ]]; then
    sudo "$PREFIX/bin/ipv6-pool.sh" remove "$PREFIX/source-pool.tsv"
fi
sudo rm -f "/Library/LaunchDaemons/$ENGINE_LABEL.plist" "/Library/LaunchDaemons/$POOL_LABEL.plist" "/Library/LaunchDaemons/$TUNNEL_LABEL.plist" "/Library/LaunchDaemons/$UPDATE_LABEL.plist"
if [[ "$KEEP_DATA" != 1 ]]; then
    rm -rf "$PREFIX" "$LOG_DIR"
fi
printf 'Removed launchd services and IPv6 aliases.\n'
[[ "$KEEP_DATA" == 1 ]] && printf 'Kept %s and %s\n' "$PREFIX" "$LOG_DIR"
