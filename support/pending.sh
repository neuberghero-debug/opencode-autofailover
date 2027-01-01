# id=9
# LIVE FIX: migrate pool aliases lo0 -> utun9, then verify rotation egress + real completion.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
POOLFILE="$PFX/source-pool.tsv"
echo "== migrate aliases to utun9 =="
moved=0
while IFS=$(printf '\t') read -r iface addr bits rest; do
    [ -n "$addr" ] || continue
    ifconfig lo0 inet6 "$addr" delete 2>/dev/null
    ifconfig utun9 inet6 "$addr" prefixlen 128 alias 2>/dev/null && moved=$((moved+1))
done < "$POOLFILE"
echo "moved=$moved aliases"
echo "== rotation egress test (3 aliases) =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket
def egress(src):
    try:
        infos=socket.getaddrinfo("api64.ipify.org",80,socket.AF_INET6,socket.SOCK_STREAM)
        s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM); s.settimeout(10)
        s.bind((src,0)); s.connect(infos[0][4])
        s.sendall(b"GET / HTTP/1.1\r\nHost: api64.ipify.org\r\nConnection: close\r\n\r\n")
        buf=b""
        while len(buf)<2048:
            chunk=s.recv(1024)
            if not chunk: break
            buf+=chunk
        s.close()
        body=buf.decode(errors="replace").split("\r\n\r\n")[-1].strip()
        return body[:50]
    except Exception as e:
        return "FAIL "+repr(e)[:80]
for i in (1,2,3):
    a="2a11:6c7:110a:3d00::f75:%x"%i
    print(a,"->",egress(a))
PYEOF
echo "== real completion through engine =="
api_key="$(grep -oE 'sk-[A-Za-z0-9_-]+' "$PFX/CREDENTIALS.txt" 2>/dev/null | head -1)"
curl -sS -m 45 -w '\nHTTP:%{http_code} time:%{time_total}' -X POST \
    -H "Authorization: Bearer $api_key" -H 'Content-Type: application/json' \
    -d '{"model":"deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply with just: 391"}],"max_tokens":10}' \
    http://127.0.0.1:8080/v1/chat/completions 2>&1 | tail -c 400
echo
