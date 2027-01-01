# id=14
# Why is the engine dead? Process state, throttle, full recent err context.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== engine launchd full =="
launchctl list org.opencodeunlimited.proxy.engine 2>&1 | head -20
echo "== engine process alive? =="
pgrep -fl opencode2api 2>&1 | head -2; echo "(pgrep done)"
echo "== run-engine wait state: listening? =="
lsof -nP -iTCP:8080 -sTCP:LISTEN 2>/dev/null | head -2; echo "(lsof done)"
echo "== engine.err last 8 lines with file mtime =="
ls -la /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1 | awk '{print "mtime:",$6,$7,$8}'
tail -8 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1
echo "== engine.log last 3 =="
tail -3 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>&1 | cut -c1-200
echo "== config valid json now? =="
/usr/bin/python3 -c 'import json; d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json")); print("valid, keys:",len(d))' 2>&1
echo "== pool wait check (what run-engine sees) =="
"$PFX/bin/ipv6-pool.sh" wait "$PFX/source-pool.tsv" 2>&1 & WPID=$!; sleep 4; kill $WPID 2>/dev/null; echo "(wait probe done rc unknown if killed)"
head -2 "$PFX/source-pool.tsv" 2>&1
