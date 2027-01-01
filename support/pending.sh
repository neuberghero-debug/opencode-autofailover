# id=18
# Tunnel service missing — bootstrap manually, capture exact error.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
TPLIST="/Library/LaunchDaemons/org.opencodeunlimited.proxy.tunnel.plist"
echo "== plist exists =="
ls -la "$TPLIST" 2>&1 | head -1
echo "== plist valid xml =="
plutil -lint "$TPLIST" 2>&1
echo "== wireguard binary present =="
ls -la "$PFX/bin/wireguard-go" 2>&1 | awk '{print $1,$NF}'
echo "== enable + bootstrap attempt, verbose =="
launchctl enable system/org.opencodeunlimited.proxy.tunnel 2>&1; echo "enable rc=$?"
out=$(launchctl bootstrap system "$TPLIST" 2>&1); echo "bootstrap rc=$? out: $out"
echo "== print-service if loaded =="
launchctl print system/org.opencodeunlimited.proxy.tunnel 2>&1 | grep -iE 'state|last exit|pid' | head -4
echo "== if failed: try kickstart path =="
if ! launchctl list org.opencodeunlimited.proxy.tunnel >/dev/null 2>&1; then
    echo "still not loaded — checking overrides db"
    launchctl print-disabled system 2>/dev/null | grep -i tunnel | head -2
    echo "--- trying bootstrap again after enable ---"
    launchctl bootstrap system "$TPLIST" 2>&1; echo "rc2=$?"
fi
echo "== final: tunnel running? =="
launchctl list org.opencodeunlimited.proxy.tunnel 2>&1 | grep -oE '"PID" = [0-9]+' | head -1
echo "== engine listening =="
lsof -nP -iTCP:8080 -sTCP:LISTEN 2>/dev/null | tail -1 | awk '{print $1,$9}'
echo "== engine health =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>&1 | head -c 200; echo
