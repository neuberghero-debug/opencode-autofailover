# id=28
# Full verification of pool-proxy release + preemptive daemon enable fixes.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
LOG=/Users/alfiehall/Library/Logs/opencode-unlimited-proxy
echo "== install finished? =="
for i in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f install-macos >/dev/null 2>&1 || break
    sleep 15
done
pgrep -f install-macos >/dev/null 2>&1 && echo "INSTALLER STILL RUNNING" || echo "installer done"
echo "== ensure all daemons enabled+bootstrapped =="
for l in engine tunnel update support pool-proxy; do
    sudo -n launchctl enable system/org.opencodeunlimited.proxy.$l 2>/dev/null
    sudo -n launchctl bootstrap system "/Library/LaunchDaemons/org.opencodeunlimited.proxy.$l.plist" 2>/dev/null
    s=$(sudo -n launchctl print system/org.opencodeunlimited.proxy.$l 2>/dev/null | awk '/state =/{print $3}')
    echo "$l: ${s:-NOT-LOADED}"
done
echo "== pool-proxy listeners =="
lsof -nP -iTCP:18080-18143 -sTCP:LISTEN 2>/dev/null | grep -c LISTEN
echo "== pool-proxy log =="
tail -2 "$LOG/pool-proxy.log" 2>/dev/null; tail -2 "$LOG/pool-proxy.err" 2>/dev/null
echo "== config state =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print("proxies:",len(d.get("proxies",[])),"warp:",d.get("warp",{}).get("enabled"))' 2>&1
echo "== egress via pool listener (which IP does upstream see) =="
curl -s --max-time 12 -x http://127.0.0.1:18080 https://api6.ipify.org 2>&1 | head -c 50
echo
echo "== engine health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>/dev/null | /usr/bin/python3 -c 'import json,sys; d=json.load(sys.stdin); print("status:",d.get("status"),"ready:",d.get("ready"))' 2>&1
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"say ok"}],"max_tokens":5}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 250
