# id=8
# Fix hypothesis test: alias on the egress interface (utun9) instead of lo0.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo "== add test alias to utun9 =="
ifconfig utun9 inet6 2a11:6c7:110a:3d00::f75:aa prefixlen 128 alias 2>&1 && echo added
echo "== python test with utun9-hosted pool source =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket
for name,src in [("pool-on-utun9","2a11:6c7:110a:3d00::f75:aa")]:
    s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM)
    s.settimeout(8)
    try:
        s.bind((src,0))
        s.connect(("2606:4700:4700::1111",443))
        print(name,"CONNECT-OK")
        # real egress check: fetch source ip as seen outside
    except Exception as e:
        print(name,"FAIL",repr(e)[:120])
    finally: s.close()
PYEOF
echo "== egress ip from utun9 alias =="
/usr/bin/python3 - <<'PYEOF' 2>&1
import socket,ssl
try:
    s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM); s.settimeout(10)
    s.bind(("2a11:6c7:110a:3d00::f75:aa",0))
    # api64.ipify.org - resolve v6 only
    infos=socket.getaddrinfo("api64.ipify.org",443,socket.AF_INET6)
    s.connect(infos[0][4])
    ctx=ssl.create_default_context()
    ss=ctx.wrap_socket(s,server_hostname="api64.ipify.org")
    ss.sendall(b"GET / HTTP/1.1\r\nHost: api64.ipify.org\r\nConnection: close\r\n\r\n")
    data=ss.recv(4096).decode(errors="replace")
    print("egress-ip-body:", data.split("\r\n\r\n")[-1][:60])
    ss.close()
except Exception as e:
    print("egress FAIL", repr(e)[:120])
PYEOF
echo "== sysctls of interest =="
sysctl net.inet6.ip6.forwarding 2>&1
sysctl net.inet6.ip6.sourcecheck 2>&1
