#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCHES=(
  "$ROOT/macos/patches/0001-warp-source-ipv6-pool.patch"
  "$ROOT/macos/patches/0002-retired-model-fallback.patch"
)
UPSTREAM="https://github.com/jasonxu114514/opencode2api.git"
VERSION="v1.4.5"
COMMIT="fe49a021694eb0a2468527d398d049b3bb6b17cf"
OUT_DIR="$ROOT/dist/macos"
SOURCE=""
ARCH=""
UNIVERSAL=0

usage() {
    cat <<'USAGE'
Usage: scripts/build-macos-engine.sh [options]

  --source DIR       Existing opencode2api checkout (default: clone v1.4.5)
  --output DIR       Output directory (default: dist/macos)
  --version TAG      Upstream tag (default: v1.4.5; pinned commit is verified)
  --arch arm64|amd64 Build one architecture (default: host architecture)
  --universal        Build arm64+amd64 and join them with lipo
  -h, --help         Show this help
USAGE
}

while (($#)); do
    case "$1" in
        --source) SOURCE="${2:?missing DIR}"; shift 2 ;;
        --output) OUT_DIR="${2:?missing DIR}"; shift 2 ;;
        --version) VERSION="${2:?missing TAG}"; shift 2 ;;
        --arch) ARCH="${2:?missing ARCH}"; shift 2 ;;
        --universal) UNIVERSAL=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v go >/dev/null 2>&1 || { printf 'Go is required: brew install go\n' >&2; exit 1; }
command -v git >/dev/null 2>&1 || { printf 'Git is required: xcode-select --install or brew install git\n' >&2; exit 1; }
for patch_file in "${PATCHES[@]}"; do
    [[ -f "$patch_file" ]] || { printf 'Missing patch: %s\n' "$patch_file" >&2; exit 1; }
done

if [[ -z "$ARCH" ]]; then
    case "$(uname -m)" in
        arm64|aarch64) ARCH="arm64" ;;
        x86_64|amd64) ARCH="amd64" ;;
        *) printf 'unsupported host architecture: %s\n' "$(uname -m)" >&2; exit 1 ;;
    esac
fi

TMP=""
cleanup() { [[ -n "$TMP" ]] && rm -rf "$TMP"; }
trap cleanup EXIT

if [[ -n "$SOURCE" ]]; then
    BUILD_SRC="$SOURCE"
    [[ -d "$BUILD_SRC/cmd/opencode2api" ]] || { printf 'not an opencode2api source tree: %s\n' "$SOURCE" >&2; exit 1; }
else
    TMP="$(mktemp -d "${TMPDIR:-/tmp}/opencode2api-build.XXXXXX")"
    BUILD_SRC="$TMP/src"
    printf 'Fetching opencode2api %s...\n' "$VERSION"
    git clone --quiet --depth 1 --branch "$VERSION" "$UPSTREAM" "$BUILD_SRC"
    actual="$(git -C "$BUILD_SRC" rev-parse HEAD)"
    [[ "$actual" == "$COMMIT" ]] || { printf 'Unexpected upstream commit: %s (expected %s)\n' "$actual" "$COMMIT" >&2; exit 1; }
fi

if ! grep -q 'SourceIPv6Pool' "$BUILD_SRC/internal/config/config.go"; then
    printf 'Applying macOS engine patches...\n'
    for patch_file in "${PATCHES[@]}"; do
        git -C "$BUILD_SRC" apply "$patch_file"
    done
fi

mkdir -p "$OUT_DIR"
version_flag="main.version=${VERSION}-macos1"

build_one() {
    local arch="$1" out="$2"
    printf 'Building darwin/%s -> %s\n' "$arch" "$out"
    (cd "$BUILD_SRC" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath -ldflags "-s -w -X $version_flag" -o "$out" ./cmd/opencode2api)
}

if ((UNIVERSAL)); then
    build_one arm64 "$OUT_DIR/opencode2api-arm64"
    build_one amd64 "$OUT_DIR/opencode2api-amd64"
    command -v lipo >/dev/null 2>&1 || { printf 'lipo is required for --universal (install Xcode CLT)\n' >&2; exit 1; }
    lipo -create "$OUT_DIR/opencode2api-arm64" "$OUT_DIR/opencode2api-amd64" -output "$OUT_DIR/opencode2api"
else
    build_one "$ARCH" "$OUT_DIR/opencode2api"
fi
chmod 0755 "$OUT_DIR/opencode2api"
shasum -a 256 "$OUT_DIR/opencode2api" | awk '{print "sha256 " $1 "  " $2}'
printf 'Built %s\n' "$OUT_DIR/opencode2api"
