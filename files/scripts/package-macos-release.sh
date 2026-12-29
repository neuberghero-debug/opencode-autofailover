#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$ROOT/dist/macos-release"
BUNDLE_NAME="opencode-unlimited-proxy-macos-native"
ZIP_NAME="$BUNDLE_NAME.zip"

usage() {
    cat <<'USAGE'
Usage: scripts/package-macos-release.sh [--output DIR]

Builds the downloadable macOS bundle with prebuilt Darwin arm64/amd64 engines
and config helpers. The resulting zip and SHA256SUMS.macos.txt are written to
the output directory.
USAGE
}

while (($#)); do
    case "$1" in
        --output) OUT_DIR="${2:?missing DIR}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v go >/dev/null 2>&1 || { printf 'Go is required to build the release binaries\n' >&2; exit 1; }
command -v git >/dev/null 2>&1 || { printf 'Git is required to fetch the pinned engine source\n' >&2; exit 1; }
command -v zip >/dev/null 2>&1 || { printf 'zip is required\n' >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/opencode-macos-release.XXXXXX")"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT

mkdir -p "$OUT_DIR"
stage="$work/$BUNDLE_NAME"
mkdir -p "$stage/dist/macos"

cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$ROOT/README.md" "$stage/"
cp -R "$ROOT/macos" "$stage/macos"
cp -R "$ROOT/tests" "$stage/tests"
mkdir -p "$stage/scripts"
cp "$ROOT/scripts/build-macos-engine.sh" "$stage/scripts/"
cp "$ROOT/scripts/install-macos.sh" "$stage/scripts/"
cp "$ROOT/scripts/uninstall-macos.sh" "$stage/scripts/"
cp "$ROOT/scripts/bootstrap-macos.sh" "$stage/scripts/"
cp "$ROOT/scripts/package-macos-release.sh" "$stage/scripts/"
chmod 0755 "$stage/scripts/"*.sh "$stage/macos/helpers/"*.sh

WG_GO_COMMIT="b3bc704ef0ee21a36298601a9e1e5ff90377ac52"
wg_src="$work/wireguard-go"
git clone -q https://git.zx2c4.com/wireguard-go "$wg_src"
git -C "$wg_src" -c advice.detachedHead=false checkout -q "$WG_GO_COMMIT"

for arch in arm64 amd64; do
    one="$work/build-$arch"
    mkdir -p "$one"
    "$ROOT/scripts/build-macos-engine.sh" --arch "$arch" --output "$one"
    mv "$one/opencode2api" "$stage/dist/macos/opencode2api-$arch"
    (cd "$ROOT/macos/opencode-configure" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath -ldflags '-s -w' -o "$stage/dist/macos/opencode-configure-$arch" .)
    (cd "$ROOT/macos/route64-provision" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath -ldflags '-s -w' -o "$stage/dist/macos/route64-provision-$arch" .)
    (cd "$ROOT/macos/wguapi" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath -ldflags '-s -w' -o "$stage/dist/macos/wguapi-$arch" .)
    (cd "$wg_src" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath -ldflags '-s -w' -o "$stage/dist/macos/wireguard-go-$arch" .)
    chmod 0755 "$stage/dist/macos/"*-$arch
done

(
    cd "$work"
    zip -qr "$ZIP_NAME" "$BUNDLE_NAME"
    mv "$ZIP_NAME" "$OUT_DIR/$ZIP_NAME"
)
(
    cd "$OUT_DIR"
    shasum -a 256 "$ZIP_NAME" | awk '{print $1 "  " $2}' > SHA256SUMS.macos.txt
)
printf 'Wrote %s\n' "$OUT_DIR/$ZIP_NAME"
printf 'Wrote %s\n' "$OUT_DIR/SHA256SUMS.macos.txt"
cat "$OUT_DIR/SHA256SUMS.macos.txt"
