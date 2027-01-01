# id=1
# Full network-stack diagnostic for the routed-tunnel egress failure.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="$HOME/Library/Application Support/opencode-unlimited-proxy"
[[ -d "$PFX" ]] || PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== utun interfaces =="
for u in $(ifconfig -l | tr ' ' '\n' | grep '^utun'); do
  ifconfig "$u" 2>/dev/null | grep -E 'inet6|flags' | head -2 | sed "s/^/$u: /"
done
echo "== v6 default routes =="
netstat -rn -f inet6 2>/dev/null | grep -E '^default' | head -4
echo "== lo0 pool aliases =="
ifconfig lo0 2>/dev/null | grep -c 'inet6 2a11'
echo "== first alias =="
ifconfig lo0 2>/dev/null | awk '/inet6 2a11/{print $2; exit}'
echo "== ping6 cloudflare direct =="
ping6 -c 2 -t 5 2606:4700:4700::1111 2>&1 | tail -2
echo "== ipify v6-only direct =="
curl -6 -s --max-time 8 https://api6.ipify.org 2>&1; echo
echo "== ipify v6-only poolbound =="
a=$(ifconfig lo0 2>/dev/null | awk '/inet6 2a11/{print $2; exit}')
[[ -n "$a" ]] && curl -6 -s --max-time 8 --interface "$a" https://api6.ipify.org 2>&1; echo
echo "== engine health =="
curl -s --max-time 5 http://127.0.0.1:8080/healthz 2>&1 | head -c 700; echo
echo "== wireguard procs =="
ps aux | grep -E 'wireguard-go|wguapi' | grep -v grep | awk '{print $11, $12}' | head -3
echo "== tunnel.log tail =="
tail -6 "$PFX/../..$HOME/Library/Logs/opencode-unlimited-proxy/tunnel.log" 2>/dev/null || tail -6 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/tunnel.log 2>/dev/null
echo "== engine.err tail =="
tail -8 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>/dev/null
echo "== warp-exits file =="
ls -la "$PFX/warp-pool.tsv" 2>/dev/null; tail -3 "$PFX/warp-pool.tsv" 2>/dev/null
echo "== route64 state =="
cat "$PFX/route64/state.json" 2>/dev/null | head -c 400; echo
