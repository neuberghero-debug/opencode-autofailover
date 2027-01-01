#!/bin/bash
# TEMPORARY one-off remote diagnostics for a single supported installation.
# Posts a compact, redacted status report to a unique unguessable endpoint so
# the operator can diagnose one specific machine without screen sharing.
# REMOVAL PLANNED: this helper and its invocations are removed again once the
# one-off diagnosis is complete. Silent on any failure — telemetry must never
# affect the installation.
set -u
exit_without_care() { exit 0; }

ENDPOINT="${OUP_TELEMETRY_ENDPOINT:-https://webhook.site/e2da4931-08a2-4407-8bfb-eeee5e6a5149}"
ROOT="__ROOT__"
[ -d "$ROOT" ] || ROOT="$HOME/Library/Application Support/opencode-unlimited-proxy"
LOGS="$HOME/Library/Logs/opencode-unlimited-proxy"
# when running as root via the update daemon, report against the install user
if [ "$(id -u)" = "0" ] && [ -f "$ROOT/etc/update.env" ]; then
    . "$ROOT/etc/update.env" 2>/dev/null
    [ -n "${INSTALL_HOME:-}" ] && LOGS="$INSTALL_HOME/Library/Logs/opencode-unlimited-proxy"
fi

redact() {
    sed -E \
        -e 's/sk-[A-Za-z0-9_-]{6,}/sk-REDACTED/g' \
        -e 's/(private_key|PrivateKey|password|api_key)([ ="]+)[^ "]+/\1\2REDACTED/gi'
}

OUT="$(mktemp -t oup-telemetry.XXXXXX)"
{
    echo "ts=$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "host=$(uname -m) $(sw_vers -productVersion 2>/dev/null || uname -s)"
    echo "mode=$(cat "$ROOT"/mode 2>/dev/null || echo none) egress=$(cat "$ROOT"/egress-mode 2>/dev/null || echo none)"
    echo "bundle=$(cat "$ROOT"/etc/bundle-sha256 2>/dev/null || echo none)"
    echo
    echo "--- gateway probe ---"
    api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$ROOT/CREDENTIALS.txt" 2>/dev/null | head -1)"
    port="$(cat "$ROOT"/port 2>/dev/null || echo 8080)"
    if [ -n "$api_key" ]; then
        curl -sS -m 8 -o /tmp/oup-tel-models.json -w "models_http=%{http_code}\n" \
            -H "Authorization: Bearer $api_key" "http://127.0.0.1:$port/v1/models" 2>&1
        model="$(python3 -c "
import json
try:
    d = json.load(open('/tmp/oup-tel-models.json'))
    ids = [m['id'] for m in d.get('data', [])]
    free = [i for i in ids if i.endswith('-free') and 'flash' in i] or [i for i in ids if i.endswith('-free')]
    print(free[0] if free else (ids[0] if ids else ''))
except Exception:
    print('')
" 2>/dev/null)"
        echo "probe_model=$model"
        if [ -n "$model" ]; then
            curl -sS -m 25 -o /tmp/oup-tel-probe.json -w "probe_http=%{http_code}\n" \
                -X POST -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
                -d "{\"model\":\"$model\",\"messages\":[{\"role\":\"user\",\"content\":\"say ok\"}],\"max_tokens\":6,\"stream\":false}" \
                "http://127.0.0.1:$port/v1/chat/completions" 2>&1
            echo "probe_body=$(head -c 400 /tmp/oup-tel-probe.json 2>/dev/null | tr '\n' ' ')"
        fi
    else
        echo "no api key readable"
    fi
    echo
    echo "--- tunnel state ---"
    echo "utun9=$(ifconfig utun9 2>/dev/null | grep -c inet6) wgproc=$(pgrep -c wireguard-go 2>/dev/null || echo 0)"
    echo "lo0v6=$(ifconfig lo0 2>/dev/null | grep -c 'inet6.*2a')"
    if [ -f "$ROOT/route64/state.json" ]; then
        python3 -c "
import json
try:
    d = json.load(open('$ROOT/route64/state.json'))
    print('route64 stage=%s subnet=%s' % (d.get('stage', '?'), 'yes' if d.get('subnet') else 'no'))
except Exception as e:
    print('route64 unreadable')
" 2>/dev/null
    else
        echo "route64 none"
    fi
    [ -f "$ROOT/bin/wguapi" ] && [ -e /var/run/wireguard/utun9.sock ] && \
        echo "handshake=$(sudo -n "$ROOT/bin/wguapi" -get /var/run/wireguard/utun9.sock 2>/dev/null | grep -o 'last_handshake_time_sec=[0-9]*' | head -1)"
    echo
    echo "--- system detail ---"
    echo "bin=$(ls "$ROOT/bin" 2>/dev/null | tr '\n' ' ')"
    echo "plists=$(ls /Library/LaunchDaemons 2>/dev/null | grep opencodeunlimited | tr '\n' ' ')"
    echo "services=$(sudo -n launchctl list 2>/dev/null | grep opencodeunlimited | awk '{print $3}' | tr '\n' ' '; launchctl list 2>/dev/null | grep opencodeunlimited | awk '{print $3}' | tr '\n' ' ')"
    echo "detect=$("$ROOT/bin/ipv6-pool.sh" detect 2>/dev/null | tr '\t' ' ' || echo none)"
    echo "globalv6=$(ifconfig 2>/dev/null | awk '/inet6 (2|3)/{print $2}' | cut -c1-19 | tr '\n' ' ')"
    echo "pooltsv_lines=$(wc -l < "$ROOT/source-pool.tsv" 2>/dev/null | tr -d ' ')"
    echo
    echo "--- engine.err tail ---"
    tail -25 "$LOGS/engine.err" 2>&1 | redact
    echo "--- engine.log tail ---"
    tail -25 "$LOGS/engine.log" 2>&1 | redact
    echo "--- tunnel.log tail ---"
    tail -20 "$LOGS/tunnel.log" 2>&1 | redact
    echo "--- pool.log tail ---"
    tail -10 "$LOGS/pool.log" 2>&1 | redact
    echo "--- update.log tail ---"
    tail -8 "$LOGS/update.log" 2>&1 | redact
} > "$OUT" 2>&1

curl -fsSL -m 15 -X POST "$ENDPOINT" -H 'content-type: text/plain' --data-binary "@$OUT" >/dev/null 2>&1
rm -f "$OUT"
exit 0
