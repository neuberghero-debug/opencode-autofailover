# id=17
# Ground truth: which helper versions are actually installed, is installer still running.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== installer still running? =="
ps aux | grep -E 'install-macos|opencode2api-amd|build-macos' | grep -v grep | head -3; echo "(ps done)"
echo "== installed run-tunnel.sh render logic =="
grep -n 'render' "$PFX/bin/run-tunnel.sh" 2>&1 | head -4
echo "== installed ipv6-pool.sh first lines =="
ls -la "$PFX/bin/" 2>&1 | grep -E 'run-tunnel|ipv6-pool|run-engine' | awk '{print $6,$7,$8,$NF}'
echo "== bundle sha marker vs installer log timing =="
ls -la "$PFX/etc/bundle-sha256" 2>&1 | awk '{print $6,$7,$8}'
cat "$PFX/etc/bundle-sha256" 2>/dev/null; echo
echo "== does new-style render exist anywhere =="
grep -l 'IFACE_NAME' "$PFX/bin/run-tunnel.sh" 2>&1 && echo HAS-IFACE-LOGIC || echo OLD-STYLE-INSTALLED
echo "== update log last 8 (full) =="
tail -8 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/update.log 2>&1
echo "== tunnel daemon full state =="
launchctl list org.opencodeunlimited.proxy.tunnel 2>&1 | grep -E 'PID|LastExit|state' | head -3
echo "== engine process cmdline =="
ps aux | grep -E 'opencode2api|run-engine' | grep -v grep | head -3; echo "(ps2 done)"
