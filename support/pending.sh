# id=26
# Wake probe: report state; if pool-proxy already installed (post-update), verify proxies live.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== bundle sha =="
cat "$PFX/etc/bundle-sha256" 2>/dev/null || echo none
echo "== daemons =="
for l in engine tunnel update support pool-proxy; do
    s=$(sudo -n launchctl print system/org.opencodeunlimited.proxy.$l 2>/dev/null | awk '/state =/{print $3}')
    echo "$l: ${s:-not-loaded}"
done
echo "== pool-proxy listeners =="
lsof -nP -iTCP:18080-18143 -sTCP:LISTEN 2>/dev/null | grep -c LISTEN || echo 0
echo "== config proxies count =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print(len(d.get("proxies",[])),"proxies; warp enabled:",d.get("warp",{}).get("enabled"))' 2>&1
echo "== proxy egress test: what IP does upstream see via first pool listener? =="
curl -s --max-time 12 -x http://127.0.0.1:18080 https://api6.ipify.org 2>&1 | head -c 60
echo
echo "== engine health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>/dev/null | /usr/bin/python3 -c 'import json,sys; d=json.load(sys.stdin); print("status:",d.get("status"),"ready:",d.get("ready"))' 2>&1
