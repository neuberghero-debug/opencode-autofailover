# id=3
# Decisive egress test: wireguard transfer counters (tx vs rx), peer ping, engine state.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
SOCK="/var/run/wireguard/utun9.sock"
echo "== uapi counters t0 =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>&1 | grep -E 'rx_bytes|tx_bytes|last_handshake' | head -6
sleep 4
echo "== uapi counters t1 (after 4s keepalive) =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>&1 | grep -E 'rx_bytes|tx_bytes|last_handshake' | head -6
echo "== ping tunnel peer ::1 =="
ping6 -c 2 2a11:6c7:f05:a3f::1 2>&1 | tail -2
echo "== ping cloudflare v6 =="
ping6 -c 2 2606:4700:4700::1111 2>&1 | tail -2
echo "== ipify v6 direct =="
curl -6 -s --max-time 8 https://api6.ipify.org 2>&1; echo
echo "== engine.err tail =="
tail -4 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1
echo "== engine health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | head -c 300; echo
echo "== wireguard-go.log =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/wireguard-go.log 2>&1
echo "== route64 state subnet =="
cat "$PFX/etc/route64-account.json" 2>/dev/null | grep -E 'subnet|routed|prefix' | head -4
