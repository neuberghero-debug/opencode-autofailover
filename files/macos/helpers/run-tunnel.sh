#!/usr/bin/env bash
# Root launchd supervisor for the Route64 WireGuard path.
#
# Stages, retried forever:
#   1. provision a Route64 account + WireGuard tunnel (waits out the new
#      account review; can take ~15-60 min on first boot)
#   2. bring up wireguard-go on a utun device and configure it via UAPI
#   3. once the handshake completes: route default IPv6 via the tunnel,
#      assign the routed /64 pool aliases on lo0, render them into the
#      engine config and restart the engine once into rotating mode
#
# Everything is idempotent; launchd KeepAlive restarts this script if
# wireguard-go dies.
set -uo pipefail

ROOT="__ROOT__"
ENGINE_LABEL="__ENGINE_LABEL__"
IFACE_NAME="utun9"
WG_SOCK_DIR="/var/run/wireguard"
WG_SOCK="$WG_SOCK_DIR/$IFACE_NAME.sock"
STATE_DIR="$ROOT/route64"
STATE="$STATE_DIR/state.json"
RESULT="$STATE_DIR/result.json"
POOLFILE="$ROOT/source-pool.tsv"
CONFIG_TEMPLATE="$ROOT/config.template.json"
CONFIG="$ROOT/config.json"
MODE_FILE="$ROOT/tunnel-mode"
WG_PID_FILE="$STATE_DIR/wireguard-go.pid"
POOL_COUNT=64

log() { printf 'run-tunnel: %s\n' "$*"; }
die() { log "FATAL: $*"; sleep 30; exit 1; }

BIN="$ROOT/bin"
export PATH="$BIN:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

mkdir -p "$STATE_DIR" "$WG_SOCK_DIR"

# --- stage 1: provisioning ------------------------------------------------
POP_ID="$(cat "$STATE_DIR/pop" 2>/dev/null || printf 47)"
while [[ ! -s "$RESULT" ]]; do
    log "running route64-provision (this includes the new-account review wait)"
    "$BIN/route64-provision" -state "$STATE" -out "$RESULT" -wait \
        -interface "$POP_ID" -poll-every 3m -poll-max 24h && break
    rc=$?
    log "provisioner exited rc=$rc; retrying in 60s"
    sleep 60
done

# shellcheck disable=SC1090
eval "$("$BIN/route64-provision" -state "$STATE" -out "$RESULT" -print)" \
    || die "could not evaluate provision result"
[[ -n "${WG_PRIVATE_KEY:-}" && -n "${SERVER_PUBKEY:-}" && -n "${ENDPOINT:-}" && -n "${POOL_PREFIX:-}" ]] \
    || die "incomplete provision result"

# --- stage 2: wireguard-go -------------------------------------------------
wg_running() {
    [[ -S "$WG_SOCK" ]] || return 1
    local pid
    pid="$(cat "$WG_PID_FILE" 2>/dev/null)" || return 1
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

if ! wg_running; then
    rm -f "$WG_SOCK"
    log "starting wireguard-go on $IFACE_NAME"
    "$BIN/wireguard-go" -f "$IFACE_NAME" \
        >>"$STATE_DIR/wireguard-go.log" 2>&1 &
    echo $! > "$WG_PID_FILE"
fi

for i in $(seq 1 30); do
    [[ -S "$WG_SOCK" ]] && break
    sleep 1
    ((i == 30)) && die "UAPI socket $WG_SOCK never appeared"
done

"$BIN/wguapi" -sock "$WG_SOCK" \
    -private-key "$WG_PRIVATE_KEY" \
    -peer-pubkey "$SERVER_PUBKEY" \
    -endpoint "$ENDPOINT" \
    -allowed-ip "::/0" \
    -persistent-keepalive 25 \
    || die "UAPI configuration failed"

ifconfig "$IFACE_NAME" inet6 "${CLIENT_ADDR%%/*}" prefixlen 128 2>/dev/null || true
ifconfig "$IFACE_NAME" mtu 1420 up || die "could not bring $IFACE_NAME up"

# --- stage 3: wait for the handshake, then flip defaults -------------------
handshake=0
for _ in $(seq 1 60); do
    ts="$("$BIN/wguapi" -sock "$WG_SOCK" -get 2>/dev/null \
        | awk -F= '$1=="last_handshake_time_sec"{print $2; exit}')"
    if [[ -n "$ts" && "$ts" != "0" ]]; then
        handshake=1
        break
    fi
    sleep 2
done
if [[ "$handshake" != 1 ]]; then
    die "no WireGuard handshake after 120s; leaving IPv6 default route untouched"
fi
log "handshake ok (peer endpoint $ENDPOINT)"

# Default IPv6 via the tunnel. We deliberately replace an existing default:
# in tunnel mode there is no usable routed prefix anyway, and engine traffic
# sourced from the pool must leave via the tunnel.
if ! route add -inet6 default -interface "$IFACE_NAME" 2>/dev/null; then
    route change -inet6 default -interface "$IFACE_NAME" 2>/dev/null || true
fi

# Pool aliases on lo0 — inbound packets arrive via the tunnel.
"$BIN/ipv6-pool.sh" render lo0 "$POOL_PREFIX" "$POOL_COUNT" 128 > "$POOLFILE.tmp" \
    && mv "$POOLFILE.tmp" "$POOLFILE" \
    || die "pool render failed"
"$BIN/ipv6-pool.sh" apply "$POOLFILE" || die "lo0 alias assignment failed"

# Rewire the engine config once: shared egress -> routed pool.
if [[ -f "$CONFIG_TEMPLATE" && ! -f "$MODE_FILE" ]]; then
    addrs="$(awk -F'\t' 'NF && $2 { printf "%s\"%s\"", (n++ ? "," : ""), $2 }' "$POOLFILE")"
    sed "s|__SOURCE_IPV6_POOL__|$addrs|" "$CONFIG_TEMPLATE" > "$CONFIG.tmp" \
        && mv "$CONFIG.tmp" "$CONFIG" && chmod 600 "$CONFIG" \
        || die "config render failed"
    # The engine runs as the install user, not root: hand the config back
    # or the engine dies on startup with permission denied.
    INSTALL_OWNER="$(stat -f '%Su' "$ROOT" 2>/dev/null || true)"
    [[ -n "$INSTALL_OWNER" ]] && chown "$INSTALL_OWNER:staff" "$CONFIG" 2>/dev/null || true
    printf 'route64\n' > "$MODE_FILE"
    printf 'routed\n' > "$ROOT/egress-mode" 2>/dev/null || true
    launchctl kickstart -k "system/$ENGINE_LABEL" 2>/dev/null || true
    log "engine restarted into routed mode ($POOL_COUNT aliases from $POOL_PREFIX)"
fi

# --- supervise -------------------------------------------------------------
WG_PID="$(cat "$WG_PID_FILE")"
wait "$WG_PID"
log "wireguard-go exited; launchd will restart the supervisor"
exit 1
