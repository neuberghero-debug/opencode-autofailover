# id=4
# End-to-end verification: full health, warp state, real chat completion through the gateway.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== full health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | python3 -c 'import sys,json
try:
    d=json.load(sys.stdin)
    print("status", d.get("status"), "ready", d.get("ready"))
    w=d.get("warp",{})
    print("warp", {k:w.get(k) for k in ("status","active","standby","cooling","size")})
    print("proxies", d.get("proxies"))
    print("issues", d.get("issues"))
except Exception as e: print("parse-err", e)' 2>&1
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
echo "have_key=$([ -n "$api_key" ] && echo yes || echo no)"
resp=$(curl -sS -m 40 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1)
echo "$resp" | tail -c 500
echo
echo "== rotation test: 3 sequential pool-bound requests =="
for i in 1 2 3; do
    a=$(ifconfig lo0 2>/dev/null | awk '/inet6 2a11/{print $2}' | sed -n "${i}p")
    out=$(curl -6 -s --max-time 10 --interface "$a" https://api64.ipify.org 2>&1)
    echo "alias$i=$a -> $out"
done
