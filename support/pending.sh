# id=30
# FINAL TEST: real completion through pool egress + rotation behavior on 429.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
LOG=/Users/alfiehall/Library/Logs/opencode-unlimited-proxy
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
echo "== completion 1 =="
curl -sS -m 90 -o /tmp/c1.json -w 'HTTP:%{http_code} time:%{time_total}s' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"reply with exactly: ok"}],"max_tokens":5}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1
echo
head -c 300 /tmp/c1.json 2>/dev/null; echo
echo "== completion 2 (different exit path) =="
curl -sS -m 90 -o /tmp/c2.json -w 'HTTP:%{http_code} time:%{time_total}s' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"count: 1 2 3"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1
echo
head -c 300 /tmp/c2.json 2>/dev/null; echo
echo "== engine proxy health state =="
curl -s --max-time 6 "http://127.0.0.1:8080/proxies/health" 2>/dev/null | head -c 400
echo
echo "== engine log last rotation events =="
grep -iE 'rotat|429|cool' "$LOG/engine.log" 2>/dev/null | tail -4
echo "== second egress: verify DIFFERENT listener gives DIFFERENT ip =="
curl -s --max-time 10 -x http://127.0.0.1:18100 https://api6.ipify.org 2>&1 | head -c 46; echo
