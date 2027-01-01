# id=10
# Post-migration state: alias flags on utun9, engine crash state, literal-IP connect test.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== utun9 alias flags (tentative?) =="
ifconfig utun9 2>&1 | grep 'inet6 2a11' | head -4
echo "== engine launchd =="
launchctl list org.opencodeunlimited.proxy.engine 2>&1 | grep -E 'PID|LastExitStatus' | head -3
echo "== engine.err tail =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.err 2>&1
echo "== engine.log tail =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/engine.log 2>&1
echo "== literal-IP connect test per alias =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket
for i in (1,2):
    a="2a11:6c7:110a:3d00::f75:%x"%i
    s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM); s.settimeout(8)
    try:
        s.bind((a,0))
        s.connect(("2606:4700:4700::1111",443))
        print(a,"CONNECT-OK")
    except Exception as e:
        print(a,"FAIL",repr(e)[:90])
    finally: s.close()
PYEOF
echo "== api64 resolution debug =="
/usr/bin/python3 -c 'import socket
try:
    for x in socket.getaddrinfo("api64.ipify.org",80,socket.AF_INET6)[:3]: print(x[4][0])
except Exception as e: print("resolv FAIL", repr(e)[:90])' 2>&1
echo "== config ownership =="
ls -laO "$PFX/config.json" 2>&1
