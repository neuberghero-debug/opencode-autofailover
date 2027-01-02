# id=29
# Re-measure after daemons had time to settle. Fix pool file ownership issue if pool-proxy can't read it.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
LOG=/Users/alfiehall/Library/Logs/opencode-unlimited-proxy
echo "== daemon states =="
for l in engine tunnel pool-proxy; do
    s=$(sudo -n launchctl print system/org.opencodeunlimited.proxy.$l 2>/dev/null | awk '/state =/{print $3}')
    echo "$l: ${s:-NOT-LOADED}"
done
echo "== pool-proxy err/log full =="
tail -4 "$LOG/pool-proxy.err" 2>/dev/null
tail -3 "$LOG/pool-proxy.log" 2>/dev/null
echo "== pool file state =="
ls -la "$PFX/source-pool.tsv" 2>&1 | head -1
head -2 "$PFX/source-pool.tsv" 2>&1
echo "== listeners now =="
lsof -nP -iTCP:18080-18143 -sTCP:LISTEN 2>/dev/null | grep -c LISTEN
echo "== config =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print("proxies:",len(d.get("proxies",[])),"first:",(d.get("proxies") or ["?"])[0],"warp:",d.get("warp",{}).get("enabled"))' 2>&1
echo "== tunnel log tail =="
tail -3 "$LOG/tunnel.log" 2>/dev/null
echo "== aliases on utun9 =="
ifconfig utun9 2>/dev/null | grep -c 'inet6 2a11'
echo "== engine.err tail =="
tail -3 "$LOG/engine.err" 2>/dev/null
echo "== egress test =="
curl -s --max-time 12 -x http://127.0.0.1:18080 https://api6.ipify.org 2>&1 | head -c 50; echo
echo "== engine health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>/dev/null | head -c 200
