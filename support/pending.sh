# id=16
# Post-install verification (installer had time to finish by now).
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== install finished? update.log tail =="
tail -4 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/update.log 2>&1
echo "== services =="
for s in engine tunnel update support; do
    pid=$(launchctl list org.opencodeunlimited.proxy.$s 2>/dev/null | grep -oE '"PID" = [0-9]+' | grep -oE '[0-9]+')
    echo "$s: pid=${pid:-none}"
done
echo "== pool file =="
head -1 "$PFX/source-pool.tsv" 2>&1; wc -l < "$PFX/source-pool.tsv" 2>/dev/null
echo "== utun9 aliases =="
ifconfig utun9 2>/dev/null | grep -c 'inet6 2a11:6c7:110a'
echo "== tunnel log tail =="
tail -3 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>&1
echo "== engine health =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>&1 | head -c 260; echo
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
echo "key prefix: ${api_key:0:6}..."
curl -sS -m 90 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 400
echo
