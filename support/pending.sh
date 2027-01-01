# id=25
# Trace which egress path a request actually takes + test direct-from-pool-IP upstream reachability.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
echo "== mark log position =="
mark=$(wc -l < /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>/dev/null)
echo "mark=$mark"
echo "== fire one completion =="
curl -sS -m 60 -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"hi"}],"max_tokens":5}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 120
echo
echo "== new engine.log lines for this request =="
tail -n +$mark /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>/dev/null | grep -oE '"msg":"[^"]*"|egress[^"]*|proxy[^"]*|direct' | sort | uniq -c | head -10
echo "== does engine offer non-warp path? proxies config =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print("proxies:",d.get("proxies")); print("warp enabled:",d.get("warp",{}).get("enabled"))' 2>&1
echo "== pool-IP direct egress test (bypasses warp entirely) =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket
# bind to pool IP, fetch upstream API root — tests if pool IP reaches internet
s=socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE if hasattr(socket,'SO_BINDTODEVICE') else 25, 0)
try:
    s.bind(("2a11:6c7:110a:3d00::f75:1",0))
    s.settimeout(8)
    s.connect(("2606:4700:4700::1111",443))
    print("pool-IP outbound TCP: OK")
except Exception as e:
    print("pool-IP outbound:", e)
s.close()
PYEOF
