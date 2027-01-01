# id=13
# Auto-update verification + full health + real completion test.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== auto-update verification =="
echo "installed sha: $(cat "$PFX/etc/bundle-sha256" 2>/dev/null)"
echo "expected sha:  c6e63996502f1b1866fc47878b3079e9778b35e141025071de59452948d10b8a"
echo "== update log tail =="
tail -4 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/update.log 2>&1
echo "== full health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | /usr/bin/python3 -m json.tool 2>/dev/null | grep -A8 'warp' | head -12
echo "== engine.err mtime (are ipv6-pool lines stale?) =="
ls -la /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1 | awk '{print $6,$7,$8}'
date -u '+now-utc: %H:%M'
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 350
echo
