# id=21
# Fetch actual on-disk template + config pool lines + helper provenance.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
PFX="/Users/alfiehall/Library/Application Support/opencode-unlimited-proxy"
echo "== template pool lines =="
grep -n 'pool\|POOL' "$PFX/config.template.json" 2>&1 | head -6
echo "== template mtime =="
ls -la "$PFX/config.template.json" 2>&1 | awk '{print $6,$7,$8}'
echo "== live config pool lines =="
grep -n 'pool\|POOL' "$PFX/config.json" 2>&1 | head -6
echo "== config template size/hash vs zip =="
shasum -a 256 "$PFX/config.template.json" 2>&1 | awk '{print $1}'
echo "== template warp block raw =="
/usr/bin/python3 -c "
s=open('$PFX/config.template.json').read()
i=s.find('warp')
print(s[max(0,i-5):i+320])
" 2>&1 | head -12
