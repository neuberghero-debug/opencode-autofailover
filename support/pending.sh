# id=19
# Wait for tunnel convergence then full end-to-end verification.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== waiting for utun9 aliases (max 100s) =="
for i in $(seq 1 20); do
    n=$(ifconfig utun9 2>/dev/null | grep -c 'inet6 2a11:6c7:110a')
    [ "${n:-0}" -gt 10 ] && echo "aliases up after ~$((i*5))s: $n" && break
    sleep 5
done
echo "utun9 aliases: ${n:-0}"
echo "== pool file iface =="
head -1 "$PFX/source-pool.tsv" 2>&1
echo "== handshake =="
tail -2 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>&1
echo "== warp status =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>/dev/null | /usr/bin/python3 -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps(d.get("warp",{})))' 2>&1
echo "== completion test 1 =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 380
echo
echo "== completion test 2 (rotation check) =="
curl -sS -m 90 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Say OK"}],"max_tokens":5}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 380
echo
