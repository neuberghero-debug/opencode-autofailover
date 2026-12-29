#!/usr/bin/env bash
set -euo pipefail
ROOT="__ROOT__"
if [[ -s "$ROOT/source-pool.tsv" ]]; then
    "$ROOT/bin/ipv6-pool.sh" wait "$ROOT/source-pool.tsv"
fi
exec "$ROOT/bin/opencode2api" -config "$ROOT/config.json"
