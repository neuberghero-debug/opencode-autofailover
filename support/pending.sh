# id=24
# Rotation burst: sequential completions, each 429 should rotate to a fresh egress.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
for n in 1 2 3 4 5; do
    echo "== attempt $n =="
    out=$(curl -sS -m 95 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
        -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
        -d "{\"model\":\"deepseek-v4.1-flash-free\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with exactly: try$n\"}],\"max_tokens\":8}" \
        http://127.0.0.1:8080/v1/chat/completions 2>&1)
    echo "$out" | tail -c 300
    echo
    echo "$out" | grep -q '"content"' && echo ">>> SUCCESS on attempt $n <<<" && break
done
echo "== warp rotation events (last 3) =="
grep -o 'replaced by[^"]*HTTP 429[^"]*' /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>/dev/null | tail -2 | cut -c1-120
echo "== warp status =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>/dev/null | /usr/bin/python3 -c 'import json,sys; d=json.load(sys.stdin); w=d.get("warp",{}); print("active:",w.get("active"),"cooling:",w.get("cooling"),"status:",w.get("status"))' 2>&1
