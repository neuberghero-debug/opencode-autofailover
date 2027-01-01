# id=6
# Alias flag inspection + control tests: tunnel-addr-source vs pool-source.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo "== lo0 alias detail (flags!) =="
ifconfig lo0 2>&1 | grep -A1 'inet6 2a11' | head -6
echo "== utun9 addresses =="
ifconfig utun9 2>&1 | grep inet6
echo "== control: ping from TUNNEL address =="
ping6 -S 2a11:6c7:f05:a3f::2 -c 1 -t 5 2606:4700:4700::1111 2>&1 | tail -2
echo "== test: ping from POOL alias =="
ping6 -S 2a11:6c7:f05:110a::x -c 1 2606:4700:4700::1111 2>/dev/null | tail -1
ping6 -S 2a11:6c7:110a:3d00::f75:1 -c 1 2606:4700:4700::1111 2>&1 | tail -2
echo "== curl bound to TUNNEL addr =="
curl -6 -s --max-time 8 --interface 2a11:6c7:f05:a3f::2 https://api64.ipify.org 2>&1; echo " (rc=$?)"
echo "== route get WITH pool source =="
route -n get -inet6 -ifscope utun9 2606:4700:4700::1111 2>&1 | head -4
echo "== how aliases applied: tunnel log pool line =="
grep -i 'pool\|alias' /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>/dev/null | tail -3
echo "== ndp/dad check =="
ndp -an 2>/dev/null | grep -i '2a11:6c7:110a' | head -3; echo "(ndp done)"
