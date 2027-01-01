# id=5
# Localize the pool-egress failure: route selection, wireguard tx movement, VPN configs, pf.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
SOCK="/var/run/wireguard/utun9.sock"
echo "== route get for v6 dest =="
route -n get -inet6 2606:4700:4700::1111 2>&1 | head -8
echo "== counters before =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>/dev/null | grep -E 'tx_bytes|rx_bytes'
echo "== pool-bound curl 10s =="
curl -6 -s --max-time 10 --interface 2a11:6c7:110a:3d00::f75:1 https://api64.ipify.org 2>&1; echo "(rc=$?)"
echo "== counters after =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>/dev/null | grep -E 'tx_bytes|rx_bytes'
echo "== vpn configs (who owns utun0-4) =="
scutil --nc list 2>&1 | head -10
echo "== pf firewall =="
pfctl -s info 2>&1 | head -3
echo "== utun0-4 detail =="
for u in utun0 utun1 utun4; do ifconfig "$u" 2>/dev/null | grep -E 'utun|inet6' | head -2; done
