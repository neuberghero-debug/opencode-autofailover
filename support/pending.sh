# id=31
# THEORY: upstream rate-limits per /64. All pool IPs share 3d00::/64.
# The broker routes a /56 -> test if OTHER /64s inside it route (fresh quota space).
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo "== test egress from a DIFFERENT /64 inside the routed /56 =="
sudo -n ifconfig utun9 inet6 2a11:6c7:110a:3d42::beef alias 2>&1
sleep 3
/usr/bin/python3 - <<'PY'
import socket
for ip in ["2a11:6c7:110a:3d42::beef","2a11:6c7:110a:3dff::1234","2a11:6c7:110a:3d80::7777"]:
    try:
        if ip != "2a11:6c7:110a:3d42::beef":
            import subprocess; subprocess.run(["sudo","-n","ifconfig","utun9","inet6",ip,"alias"],capture_output=True)
            import time; time.sleep(2)
        s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM); s.settimeout(10)
        s.bind((ip,0)); s.connect(("2606:4700:20::681a:ae5",443))
        print(ip,"CONNECT-OK")
        s.close()
    except Exception as e:
        print(ip,"FAIL",e)
PY
echo "== what does upstream see via a non-3d00 ip (real http) =="
curl -s --max-time 12 --interface 2a11:6c7:110a:3d42::beef https://api6.ipify.org 2>&1 | head -c 46; echo
echo "== does upstream 429 reset on the new /64? direct bind opencode api =="
/usr/bin/python3 - <<'PY'
import socket,ssl
ip="2a11:6c7:110a:3d42::beef"
try:
    s=socket.socket(socket.AF_INET6,socket.SOCK_STREAM); s.settimeout(15)
    s.bind((ip,0)); s.connect(("opencode.ai",443))
    ctx=ssl.create_default_context(); s=ctx.wrap_socket(s,server_hostname="opencode.ai")
    req=b"GET / HTTP/1.1\r\nHost: opencode.ai\r\nConnection: close\r\n\r\n"
    s.sendall(req)
    print("opencode.ai from 3d42::beef ->", s.recv(80).split(b"\r\n")[0])
    s.close()
except Exception as e:
    print("FAIL",e)
PY
