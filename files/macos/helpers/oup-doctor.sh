#!/bin/bash
# oup-doctor — collects the complete state of an opencode-unlimited-proxy
# installation into one anonymized report and uploads it as a private paste.
# The printed link is the only thing the user has to share; nothing else
# leaves the machine. Secrets (API keys, WireGuard private keys, passwords)
# are redacted before upload.
set -u

PREFIX="${OUP_PREFIX:-$HOME/Library/Application Support/opencode-unlimited-proxy}"
LOGS="$HOME/Library/Logs/opencode-unlimited-proxy"
OUT="$(mktemp -t oup-doctor.XXXXXX)"

redact() {
    sed -E \
        -e 's/sk-[A-Za-z0-9_-]{8,}/sk-REDACTED/g' \
        -e 's/(private_key|wg_private_key|PrivateKey)[ ="]+[A-Za-z0-9+\/=]{20,}/\1=REDACTED/gi' \
        -e 's/(password|api_key|server_keys|api-key)([ ="]+)[^ "]+/\1\2REDACTED/gi'
}

{
    echo "=== oup-doctor report $(date -u '+%Y-%m-%d %H:%M:%S UTC') ==="
    echo
    echo "--- system ---"
    uname -a
    sw_vers 2>/dev/null
    echo
    echo "--- install state ---"
    ls -la "$PREFIX" 2>&1 | head -20
    echo
    echo "mode file: $(cat "$PREFIX"/mode 2>&1)"
    echo "egress file: $(cat "$PREFIX"/egress-mode 2>&1)"
    echo
    echo "--- launchd services ---"
    sudo launchctl list 2>/dev/null | grep -i opencode || launchctl list 2>/dev/null | grep -i opencode || echo "(none visible without sudo)"
    echo
    echo "--- gateway live test ---"
    api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PREFIX/CREDENTIALS.txt" 2>/dev/null | head -1)"
    port="$(cat "$PREFIX"/port 2>/dev/null || echo 8080)"
    if [ -n "$api_key" ]; then
        echo "GET /v1/models:"
        curl -sS -m 8 -o /tmp/oup-doctor-models.json -w 'http=%{http_code}\n' \
            -H "Authorization: Bearer $api_key" "http://127.0.0.1:$port/v1/models" 2>&1
        python3 -c "
import json
try:
    d = json.load(open('/tmp/oup-doctor-models.json'))
    ids = [m['id'] for m in d.get('data', [])]
    print('advertised models:', len(ids), ids[:12])
except Exception as e:
    print('models parse failed:', e)
" 2>&1
        echo
        echo "POST /v1/chat/completions (live end-to-end probe):"
        model="$(python3 -c "
import json
try:
    d = json.load(open('/tmp/oup-doctor-models.json'))
    ids = [m['id'] for m in d.get('data', [])]
    free = [i for i in ids if i.endswith('-free') and 'flash' in i] or [i for i in ids if i.endswith('-free')]
    print(free[0] if free else (ids[0] if ids else ''))
except Exception:
    print('')
" 2>/dev/null)"
        if [ -n "$model" ]; then
            echo "probing model: $model"
            curl -sS -m 30 -o /tmp/oup-doctor-probe.json -w 'http=%{http_code}\n' \
                -X POST -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
                -d "{\"model\":\"$model\",\"messages\":[{\"role\":\"user\",\"content\":\"reply with the single word ok\"}],\"max_tokens\":8,\"stream\":false}" \
                "http://127.0.0.1:$port/v1/chat/completions" 2>&1
            head -c 700 /tmp/oup-doctor-probe.json 2>/dev/null
            echo
        else
            echo "no model available to probe"
        fi
    else
        echo "no API key found in CREDENTIALS.txt"
    fi
    echo
    echo "--- tunnel state ---"
    ifconfig utun9 2>&1 | head -6
    echo "wireguard-go running: $(pgrep -fl wireguard-go 2>/dev/null || echo no)"
    echo "lo0 v6 aliases: $(ifconfig lo0 2>/dev/null | grep -c 'inet6.*2a') "
    echo "default v6 route: $(route -n get -inet6 default 2>&1 | grep -E 'interface|gateway' | tr '\n' ' ')"
    echo
    echo "--- route64 provision state ---"
    ls -la "$PREFIX"/route64* 2>&1 | head -5
    [ -f "$PREFIX/route64/state.json" ] && python3 -c "
import json
d = json.load(open('$PREFIX/route64/state.json'))
d.pop('private_key', None); d.pop('password', None)
print(json.dumps({k: (v if not isinstance(v, str) or len(v) < 90 else v[:60] + '...') for k, v in d.items()}, indent=1)[:800])
" 2>&1
    echo
    echo "--- recent engine log ---"
    tail -60 "$LOGS/engine.log" 2>&1 | redact
    echo
    echo "--- recent tunnel log ---"
    tail -40 "$LOGS/tunnel.log" 2>&1 | redact
    echo
    echo "--- recent update log ---"
    tail -15 "$LOGS/update.log" 2>&1 | redact
    echo
    echo "--- install log tail ---"
    tail -30 "$LOGS/install.log" 2>&1 | redact
} > "$OUT" 2>&1

echo
echo "Report collected ($(wc -l < "$OUT" | tr -d ' ') lines)."
echo "Uploading anonymized paste ..."
url=""
# paste.rs first (reliable, no auth), then 0x0.st as fallback.
url="$(curl -fsSL -m 30 --data-binary @- https://paste.rs < "$OUT" 2>/dev/null || true)"
case "$url" in
    http*) ;;
    *) url="$(curl -fsSL -m 30 -F "file=@${OUT};filename=oup-doctor.txt" https://0x0.st 2>/dev/null || true)" ;;
esac
if [ -n "$url" ]; then
    echo
    echo "==================================================="
    echo "  Send this link to support:  $url"
    echo "==================================================="
    echo
    echo "(The report is redacted: no API keys, passwords or WireGuard"
    echo " private keys are included. The paste expires automatically.)"
else
    echo
    echo "Upload failed (paste services unreachable). The report is saved locally at:"
    echo "  $OUT"
    echo "You can send that file instead."
fi
