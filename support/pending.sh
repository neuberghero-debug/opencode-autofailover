# id=2
# Repair round 1: fix config ownership, restart tunnel+engine, re-measure.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== chown config =="
chown alfiehall:staff "$PFX/config.json" 2>&1
chmod 600 "$PFX/config.json" 2>&1
ls -la "$PFX/config.json" 2>&1
echo "== restart tunnel =="
launchctl kickstart -k system/org.opencodeunlimited.proxy.tunnel 2>&1
sleep 10
echo "== restart engine =="
launchctl kickstart -k system/org.opencodeunlimited.proxy.engine 2>&1
sleep 6
echo "== wireguard procs =="
ps aux | grep wireguard-go | grep -v grep | awk '{print $2, $11, $12}' | head -2
echo "== utun list =="
ifconfig -l 2>&1
echo "== utun9 iface =="
ifconfig utun9 2>&1 | head -4
echo "== v6 defaults =="
netstat -rn -f inet6 2>/dev/null | grep '^default' | head -6
echo "== tunnel.log tail =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>&1
echo "== engine health =="
curl -s --max-time 5 http://127.0.0.1:8080/healthz 2>&1 | head -c 400; echo
echo "== ipify v6 direct =="
curl -6 -s --max-time 8 https://api6.ipify.org 2>&1; echo
echo "== launchd services =="
launchctl list 2>/dev/null | grep -i opencode | head -6
echo "== disabled check =="
launchctl print-disabled system 2>/dev/null | grep -i opencode | head -6
