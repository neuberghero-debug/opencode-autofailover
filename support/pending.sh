# id=20
# Engine had time to initialize — retest + capture why if still down.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== engine process =="
pgrep -fl opencode2api 2>&1 | head -1; echo "(pgrep done)"
echo "== listening =="
lsof -nP -iTCP:8080 -sTCP:LISTEN 2>/dev/null | tail -1 | awk '{print $1,$9}'; echo "(lsof done)"
echo "== engine.err tail =="
tail -4 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1 | cut -c1-200
echo "== engine.log tail =="
tail -3 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>&1 | cut -c1-220
echo "== health =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>&1 | head -c 150; echo
echo "== completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 380
echo
