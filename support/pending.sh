# id=15
# Trigger the production auto-update path end-to-end, then verify install + engine + completion.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== kickstart update daemon =="
launchctl kickstart system/org.opencodeunlimited.proxy.update 2>&1 && echo kicked
echo "== watch install progress (max 6min) =="
for i in $(seq 1 36); do
    sleep 10
    sha="$(cat "$PFX/etc/bundle-sha256" 2>/dev/null)"
    if [ "$sha" = "834fc272294cafad27547994ac420c23f3308e881ef4238f3a4cb081b7db90c0" ]; then
        echo "NEW RELEASE INSTALLED after ~$((i*10))s"
        break
    fi
done
echo "installed sha: $sha"
echo "== update.log tail =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/update.log 2>&1
echo "== services =="
for s in engine tunnel update support; do
    st=$(launchctl list org.opencodeunlimited.proxy.$s 2>/dev/null | awk -F'"' '/PID/{print "PID "$2}' | head -1)
    [ -z "$st" ] && st=$(launchctl list org.opencodeunlimited.proxy.$s 2>/dev/null | grep -o '"PID" = [0-9]*' | head -1)
    echo "$s: ${st:-not-loaded}"
done
echo "== pool file iface column =="
head -1 "$PFX/source-pool.tsv" 2>&1
echo "== utun9 alias count =="
ifconfig utun9 2>/dev/null | grep -c 'inet6 2a11:6c7:110a'
echo "== engine health =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | head -c 200; echo
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 350
echo
