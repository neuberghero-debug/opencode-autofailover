#!/usr/bin/env bash
set -euo pipefail

# curl -fsSL https://neuberghero-debug.github.io/opencode-autofailover/install.sh | bash

if [[ -z "${OUP_BOOTSTRAP_COPY:-}" && ( "$0" == "bash" || "$0" == "-bash" || "$0" == "sh" ) ]]; then
    script_copy="$(mktemp "${TMPDIR:-/tmp}/opencode-unlimited-install.XXXXXX.sh")"
    cat > "$script_copy"
    chmod 0700 "$script_copy"
    set +e
    OUP_BOOTSTRAP_COPY=1 bash "$script_copy" "$@" </dev/null
    rc=$?
    set -e
    rm -f "$script_copy"
    exit "$rc"
fi

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            cat <<'USAGE'
Usage:
  curl -fsSL https://neuberghero-debug.github.io/opencode-autofailover/install.sh | bash

Optional environment overrides:
  OUP_IPV6_PREFIX=2001:db8:1234:5600::/64   routed /64 to use
  OUP_INTERFACE=en0                          interface for IPv6 aliases
  OUP_INSTALL_OPENCODE=0                     do not install OpenCode when missing
  OUP_BASE_URL=https://example.test          mirror containing download/
USAGE
            exit 0
            ;;
    esac
done

BASE_URL="${OUP_BASE_URL:-https://neuberghero-debug.github.io/opencode-autofailover}"
ZIP_NAME="opencode-unlimited-proxy-macos-native.zip"
SUMS_NAME="SHA256SUMS.macos.txt"
APP_NAME="opencode-unlimited-proxy"
PREFIX="$HOME/Library/Application Support/$APP_NAME"

fail() { printf 'bootstrap: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }

[[ "$(uname -s)" == "Darwin" ]] || fail "this installer is for macOS"
for tool in curl shasum unzip install awk sed openssl; do
    command -v "$tool" >/dev/null 2>&1 || fail "missing required macOS tool: $tool"
done

machine="$(uname -m)"
case "$machine" in
    arm64|aarch64) arch="arm64" ;;
    x86_64|amd64)
        arch="amd64"
        if [[ "$(sysctl -n sysctl.proc_translated 2>/dev/null || printf 0)" == "1" ]]; then
            arch="arm64"
        fi
        ;;
    *) fail "unsupported Mac architecture: $machine" ;;
esac

cat <<INTRO
================================================================
 opencode-unlimited-proxy — macOS one-command installer
================================================================

What you are installing
-----------------------
A local gateway on http://127.0.0.1:8080 that makes OpenCode's free
tier effectively unlimited. It fans every request out over several
Cloudflare WARP exits and rotates both the exit and its source IP the
moment one of them hits a quota limit (HTTP 429) — at runtime, without
restarting anything. You do not need to think about any of this after
today.

What this installer will do, step by step
-----------------------------------------
  1. Download the signed/checksummed native macOS bundle and verify
     its SHA-256 before touching anything else.
  2. Install OpenCode itself if you do not have it yet.
  3. Install the gateway plus its launchd services (start at login,
     restart on crash) and configure the provider in your OpenCode
     config automatically. Nothing outside your home directory and
     /Library/LaunchDaemons is touched.
  4. Pick the best connectivity mode automatically:
     - your network already routes an IPv6 /64 to this Mac
       -> full rotation, done immediately
     - it does not (almost every consumer connection)
       -> a background daemon creates a free Route64 account all by
          itself, requests a WireGuard tunnel, waits out the broker's
          new-account review (usually under an hour), and then switches
          the gateway into full rotation without you doing anything.
          The gateway works in the meantime.
  5. Print your API endpoint, dashboard URL and credentials at the end.

Why sudo is needed
------------------
LaunchDaemons and, in tunnel mode, the IPv6 tunnel interface require
root. You will be asked for your password once or twice.

Terms
-----
Cloudflare's WARP terms apply: https://www.cloudflare.com/application/terms/
Continuing with this installer is the acceptance step.

INTRO

# Interactive confirmation when a terminal is available; curl|bash runs
# this script with stdin detached, so read from /dev/tty directly.
if [[ -t 0 || -r /dev/tty ]] && [[ "${OUP_ASSUME_YES:-0}" != "1" ]]; then
    printf 'Press Enter to start the installation (Ctrl-C to abort) '
    # shellcheck disable=SC2162
    read -r _ </dev/tty 2>/dev/null || true
    printf '\n'
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/opencode-unlimited-proxy.XXXXXX")"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT

info "Downloading $ZIP_NAME"
curl -fsSL --retry 3 --connect-timeout 15 "$BASE_URL/download/$ZIP_NAME" -o "$work/$ZIP_NAME"
curl -fsSL --retry 3 --connect-timeout 15 "$BASE_URL/download/$SUMS_NAME" -o "$work/$SUMS_NAME"

info "Verifying SHA-256"
(cd "$work" && shasum -a 256 -c "$SUMS_NAME" >/dev/null)
OUP_BUNDLE_SHA256="$(awk -v z="$ZIP_NAME" '$2 == z {print $1}' "$work/$SUMS_NAME" | tr -d '[:space:]')"
export OUP_BUNDLE_SHA256

info "Unpacking"
unzip -q "$work/$ZIP_NAME" -d "$work/unpack"
pkg="$work/unpack/opencode-unlimited-proxy-macos-native"
[[ -d "$pkg" ]] || fail "bundle layout is unexpected"

engine="$pkg/dist/macos/opencode2api-$arch"
config_helper="$pkg/dist/macos/opencode-configure-$arch"
[[ -x "$engine" ]] || fail "missing Darwin/$arch engine in bundle"
[[ -x "$config_helper" ]] || fail "missing Darwin/$arch config helper in bundle"

if ! command -v opencode >/dev/null 2>&1 && [[ ! -x "$HOME/.opencode/bin/opencode" ]]; then
    if [[ "${OUP_INSTALL_OPENCODE:-1}" != "0" ]]; then
        info "OpenCode not found; installing it first"
        curl -fsSL --retry 3 --connect-timeout 15 https://opencode.ai/v2/install -o "$work/opencode-install.sh"
        bash "$work/opencode-install.sh" </dev/null
    else
        info "OpenCode not found; continuing because OUP_INSTALL_OPENCODE=0"
    fi
fi

install_args=(--binary "$engine" --config-helper "$config_helper" --accept-tos)
mode="routed IPv6 rotation"
if [[ -n "${OUP_IPV6_PREFIX:-}" ]]; then
    install_args+=(--ipv6-prefix "$OUP_IPV6_PREFIX")
    [[ -n "${OUP_INTERFACE:-}" ]] && install_args+=(--interface "$OUP_INTERFACE")
else
    detected_ipv6="$("$pkg/macos/helpers/ipv6-pool.sh" detect 2>/dev/null || true)"
    if [[ -z "$detected_ipv6" ]]; then
        if [[ -x "$pkg/dist/macos/wireguard-go-$arch" ]]; then
            mode="automatic Route64 tunnel (full IPv6 rotation activates in the background)"
        else
            install_args+=(--allow-shared-egress)
            mode="basic WARP mode (no routed IPv6 /64 detected)"
        fi
    fi
fi

if [[ -d "$PREFIX" ]]; then
    info "Existing installation found; refreshing it"
    install_args+=(--force)
    creds="$PREFIX/CREDENTIALS.txt"
    if [[ -f "$creds" ]]; then
        old_key="$(awk -F': +' '/^API key:/{print $2; exit}' "$creds" 2>/dev/null || true)"
        old_password="$(awk -F': +' '/^Password:/{print $2; exit}' "$creds" 2>/dev/null || true)"
        old_api_port="$(sed -n 's|^API: *http://127\.0\.0\.1:\([0-9][0-9]*\)/v1|\1|p' "$creds" 2>/dev/null | head -1)"
        old_webui_port="$(sed -n 's|^WebUI: *http://127\.0\.0\.1:\([0-9][0-9]*\)|\1|p' "$creds" 2>/dev/null | head -1)"
        [[ -n "$old_key" ]] && install_args+=(--api-key "$old_key")
        [[ -n "$old_password" ]] && install_args+=(--webui-password "$old_password")
        [[ "$old_api_port" =~ ^[0-9]+$ ]] && install_args+=(--api-port "$old_api_port")
        [[ "$old_webui_port" =~ ^[0-9]+$ ]] && install_args+=(--webui-port "$old_webui_port")
    fi
fi

info "Installing gateway ($mode)"
"$pkg/scripts/install-macos.sh" "${install_args[@]}"

cat <<DONE

Bootstrap finished.
Mode: $mode

Try OpenCode now:
  opencode run "23*17 ?"

If your shell says "opencode: command not found", open a new Terminal window or run:
  export PATH="$HOME/.opencode/bin:$PATH"

Dashboard and credentials are printed above and stored in:
  $PREFIX/CREDENTIALS.txt
DONE

if [[ "$mode" == basic* ]]; then
    cat <<'BASIC'

This Mac did not expose a globally routed IPv6 /64, so the gateway was still
installed, but quota rotation across egress blocks is disabled by the network.
If your ISP or router delegates a /64 later, rerun the same curl command and
the installer will switch to full IPv6 rotation automatically.
BASIC
elif [[ "$mode" == automatic* ]]; then
    cat <<'TUNNEL'

No native routed IPv6 /64 was found, so the installer enabled the automatic
Route64 WireGuard tunnel. A background daemon is creating the tunnel account,
waiting out the broker's new-account review (usually under an hour) and then
switches the gateway into full /64 rotation by itself. The gateway works
immediately in the meantime. Follow progress with:
  tail -f "$HOME/Library/Logs/opencode-unlimited-proxy/tunnel.log"
TUNNEL
fi
