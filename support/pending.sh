# id=11
# Engine config validation error investigation + live completion test.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== engine health now =="
curl -s --max-time 6 http://127.0.0.1:8080/healthz 2>&1 | head -c 250; echo
echo "== engine.err latest 3 =="
tail -3 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1
echo "== config: model groups/order sections (keys redacted) =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import json
try:
    d=json.load(open("/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy/config.json"))
    def walk(o,path=""):
        if isinstance(o,dict):
            for k,v in o.items():
                kl=k.lower()
                if any(t in kl for t in ("order","group","model")):
                    s=json.dumps(v)[:200]
                    print(path+"/"+k,"=",s)
                walk(v,path+"/"+k)
        elif isinstance(o,list):
            for i,x in enumerate(o[:8]): walk(x,path+"[%d]"%i)
    walk(d)
    print("top keys:", sorted(d.keys())[:20])
except Exception as e: print("cfg parse FAIL", repr(e)[:100])
PYEOF
echo "== real completion test =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 60 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 400
echo
