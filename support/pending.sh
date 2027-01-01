# id=22
# Remote fix: substitute real pool addresses for the "__POOL__" sentinel in config.json.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== substituting pool addresses into config.json =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import json, re
pfx="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
addrs=[]
for line in open(pfx+"/source-pool.tsv"):
    parts=line.split("\t")
    if len(parts)>=2 and parts[1].strip():
        addrs.append(parts[1].strip())
print("pool addrs:", len(addrs))
if not addrs:
    raise SystemExit("no pool addresses, aborting")
p=pfx+"/config.json"
s=open(p).read()
if '"__POOL__"' in s:
    inner=",\n      ".join('"%s"'%a for a in addrs)
    s=s.replace('"__POOL__"', inner, 1)
    open(p,"w").write(s)
    print("substituted")
elif '__SOURCE_IPV6_POOL__' in s:
    inner=",".join('"%s"'%a for a in addrs)
    s=s.replace('__SOURCE_IPV6_POOL__', inner, 1)
    open(p,"w").write(s)
    print("substituted-marker")
else:
    print("no placeholder found — already substituted?")
d=json.load(open(p))
pool=d.get("warp",{}).get("source_ipv6_pool",[])
print("config pool entries now:", len(pool), "first:", pool[0][:30] if pool else "none")
PYEOF
chown alfiehall:staff "$PFX/config.json" 2>/dev/null
echo "== wait 20s for engine config reload =="
sleep 20
echo "== engine.err fresh =="
tail -2 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1 | cut -c1-160
echo "== health =="
curl -s --max-time 8 http://127.0.0.1:8080/healthz 2>&1 | head -c 150; echo
echo "== THE completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 90 -w '\nHTTP:%{http_code} t:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 400
echo
