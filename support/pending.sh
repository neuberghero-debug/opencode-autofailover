# id=7
# Definitive kernel-level test: raw socket bind+connect per source, errno + tx movement.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
SOCK="/var/run/wireguard/utun9.sock"
echo "== tx before =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>/dev/null | grep -E '^tx_bytes'
echo "== python socket tests =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket
tests = [("pool","2a11:6c7:110a:3d00::f75:1"),("tunnel","2a11:6c7:f05:a3f::2"),("default-src","")]
for name,src in tests:
    s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM)
    s.settimeout(6)
    try:
        if src: s.bind((src,0))
        s.connect(("2606:4700:4700::1111",443))
        print(name,"CONNECT-OK")
    except Exception as e:
        print(name,"FAIL",repr(e)[:120])
    finally: s.close()
PYEOF
echo "== tx after =="
"$PFX/bin/wguapi" -sock "$SOCK" -get 2>/dev/null | grep -E '^tx_bytes'
