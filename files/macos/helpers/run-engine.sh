#!/usr/bin/env bash
set -euo pipefail
ROOT="__ROOT__"
"$ROOT/bin/ipv6-pool.sh" wait "$ROOT/source-pool.tsv"
exec "$ROOT/bin/opencode2api" -config "$ROOT/config.json"
