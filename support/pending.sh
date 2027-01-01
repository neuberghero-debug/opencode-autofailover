# id=23
# Verify file state, then hard-restart engine and test.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== is __POOL__ back in the file? (writer check) =="
grep -c '__POOL__' "$PFX/config.json" 2>&1
echo "== pool entries on disk =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print(len(d.get("warp",{}).get("source_ipv6_pool",[])))' 2>&1
echo "== file mtime vs now =="
ls -la "$PFX/config.json" | awk '{print $6,$7,$8}'; date -u '+now %H:%M'
echo "== hard restart engine =="
launchctl kickstart -k system/org.opencodeunlimited.proxy.engine 2>&1 && echo kicked
sleep 12
echo "== engine.err fresh =="
tail -2 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1 | cut -c1-160
echo "== health =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>&1 | head -c 150; echo
echo "== completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 400
echo
