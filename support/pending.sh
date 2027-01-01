# id=12
# Fix config: strip self-managed rotation/prefer keys (engine regenerates them).
# Plus: tunnel daemon state after alias failure.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== config fix =="
cp "$PFX/config.json" "$PFX/config.json.bak-id12" 2>/dev/null
/usr/bin/python3 - <<'PYEOF' 2>&1
import json
p="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json"
d=json.load(open(p))
removed=[]
for k in ("rotation","prefer"):
    if k in d:
        del d[k]; removed.append(k)
json.dump(d,open(p,"w"),indent=2)
print("removed:",removed or "none")
PYEOF
chown alfiehall:staff "$PFX/config.json" 2>/dev/null; echo "ownership restored"
echo "== tunnel daemon state =="
launchctl list org.opencodeunlimited.proxy.tunnel 2>&1 | grep -E 'PID|LastExitStatus' | head -2
echo "== tunnel.log tail =="
tail -6 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>&1
echo "== utun9 pool alias count =="
ifconfig utun9 2>/dev/null | grep -c 'inet6 2a11:6c7:110a'
echo "== wireguard alive =="
pgrep -fl wireguard-go 2>&1 | head -1
echo "== wait 10s then engine health =="
sleep 10
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | head -c 220; echo
echo "== engine.err fresh lines =="
tail -2 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1
