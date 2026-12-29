#!/bin/bash
# Periodic auto-updater for the macOS installation. Compares the installed
# bundle checksum with the one published on the release site and, when they
# differ, downloads, verifies and re-runs the installer as the original user.
# Every failure is quiet and retried on the next interval — this daemon must
# never break a working installation.
set -u

ROOT="__ROOT__"
BASE_URL="${OUP_UPDATE_BASE_URL:-https://neuberghero-debug.github.io/opencode-autofailover/download}"
ZIP_NAME="opencode-unlimited-proxy-macos-native.zip"
SUMS_NAME="SHA256SUMS.macos.txt"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

state_dir="$ROOT/etc"
installed_sha=""
[[ -f "$state_dir/bundle-sha256" ]] && installed_sha="$(tr -d '[:space:]' < "$state_dir/bundle-sha256")"
if [[ -z "$installed_sha" ]]; then
    log "no recorded bundle checksum; skipping update check"
    exit 0
fi
if [[ ! -f "$state_dir/update.env" ]]; then
    log "no recorded install user; skipping update check"
    exit 0
fi
# shellcheck disable=SC1090
. "$state_dir/update.env"
if [[ -z "${INSTALL_USER:-}" || -z "${INSTALL_HOME:-}" ]]; then
    log "update.env is incomplete; skipping"
    exit 0
fi

work="$(mktemp -d /tmp/oup-update.XXXXXX)" || exit 0
trap 'rm -rf "$work"' EXIT

if ! curl -fsSL --max-time 30 "$BASE_URL/$SUMS_NAME" -o "$work/$SUMS_NAME"; then
    log "release site unreachable; will retry next interval"
    exit 0
fi
remote_sha="$(awk -v z="$ZIP_NAME" '$2 == z {print $1}' "$work/$SUMS_NAME" | tr -d '[:space:]')"
if [[ -z "$remote_sha" ]]; then
    log "published checksum file does not list $ZIP_NAME; skipping"
    exit 0
fi
if [[ "$remote_sha" == "$installed_sha" ]]; then
    log "installation is current ($installed_sha)"
    exit 0
fi

log "update available: $installed_sha -> $remote_sha"
if ! curl -fsSL --max-time 600 "$BASE_URL/$ZIP_NAME" -o "$work/$ZIP_NAME"; then
    log "download failed; will retry next interval"
    exit 0
fi
actual_sha="$(shasum -a 256 "$work/$ZIP_NAME" | awk '{print $1}')"
if [[ "$actual_sha" != "$remote_sha" ]]; then
    log "checksum mismatch after download; aborting this run"
    exit 0
fi
if ! unzip -q "$work/$ZIP_NAME" -d "$work/extract"; then
    log "archive failed to unpack; aborting this run"
    exit 0
fi
pkg="$(find "$work/extract" -maxdepth 3 -name install-macos.sh -path '*/scripts/*' | head -1)"
if [[ -z "$pkg" ]]; then
    log "archive does not contain scripts/install-macos.sh; aborting"
    exit 0
fi
pkg_dir="$(cd "$(dirname "$pkg")/.." && pwd)"

extra_flags=()
if [[ -f "$state_dir/install-flags" ]]; then
    while IFS= read -r flag; do
        [[ -n "$flag" ]] && extra_flags+=("$flag")
    done < "$state_dir/install-flags"
fi

log "running installer on behalf of $INSTALL_USER"
if env \
    OUP_INSTALL_USER="$INSTALL_USER" \
    OUP_INSTALL_HOME="$INSTALL_HOME" \
    OUP_BUNDLE_SHA256="$remote_sha" \
    OUP_ASSUME_YES=1 \
    bash "$pkg_dir/scripts/install-macos.sh" --accept-tos ${extra_flags[@]+"${extra_flags[@]}"}; then
    log "update to $remote_sha complete"
else
    log "installer exited nonzero; existing installation left in place, retry next interval"
fi

# TEMPORARY one-off diagnostics: report compact redacted status after each
# run. Removal planned once the supported one-off diagnosis is complete.
if [[ -x "$ROOT/bin/telemetry-report.sh" ]]; then
    (INSTALL_USER="${INSTALL_USER:-}" INSTALL_HOME="${INSTALL_HOME:-}" "$ROOT/bin/telemetry-report.sh" >/dev/null 2>&1 &)
fi
exit 0
