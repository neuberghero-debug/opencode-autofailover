# id=27
# Revive update daemon, trigger update to pool-proxy release, verify chain.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== why update daemon not loaded: enable state + bootstrap =="
sudo -n launchctl enable system/org.opencodeunlimited.proxy.update 2>&1 | head -1
sudo -n launchctl bootstrap system "/Library/LaunchDaemons/org.opencodeunlimited.proxy.update.plist" 2>&1 | head -1
sleep 2
sudo -n launchctl kickstart -k system/org.opencodeunlimited.proxy.update 2>&1 | head -1
echo "kicked"
echo "== wait for update cycle (download+install takes minutes) =="
for i in $(seq 1 40); do
    sleep 12
    sha=$(cat "$PFX/etc/bundle-sha256" 2>/dev/null)
    [ "${sha:0:8}" = "05a4253e" ] && echo "NEW RELEASE INSTALLED after $((i*12))s" && break
    [ $((i % 10)) = 0 ] && echo "still old sha ${sha:0:8} ($((i*12))s)"
done
echo "== final state =="
cat "$PFX/etc/bundle-sha256" 2>/dev/null | head -c 12
echo
echo "== update log tail =="
tail -5 /Users/alfiehall/Library/Logs/opencode-unlimited-proxy/update.log 2>/dev/null
