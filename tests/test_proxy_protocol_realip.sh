#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Verify ins-xray.sh and update.sh syntax
bash -n "$REPO_ROOT/ins-xray.sh"
bash -n "$REPO_ROOT/update.sh"

# Check ins-xray.sh configures proxy_protocol on 1011/1014 while keeping 1010/1013 for SlowDNS/local
grep -q 'listen 1010 so_keepalive=on reuseport;' "$REPO_ROOT/ins-xray.sh"
grep -q 'listen 1011 proxy_protocol so_keepalive=on reuseport;' "$REPO_ROOT/ins-xray.sh"
grep -q 'listen 1013 http2 so_keepalive=on reuseport;' "$REPO_ROOT/ins-xray.sh"
grep -q 'listen 1014 http2 proxy_protocol so_keepalive=on reuseport;' "$REPO_ROOT/ins-xray.sh"
grep -q 'real_ip_header proxy_protocol;' "$REPO_ROOT/ins-xray.sh"
grep -q '00-realip-cf.conf' "$REPO_ROOT/ins-xray.sh"
grep -q 'server ws_proxy_server 127.0.0.1:1011 send-proxy' "$REPO_ROOT/ins-xray.sh"
grep -q 'server grpc_proxy_server 127.0.0.1:1014 send-proxy' "$REPO_ROOT/ins-xray.sh"
grep -q 'server ws_server 127.0.0.1:1010' "$REPO_ROOT/ins-xray.sh"

# Check update.sh keeps ws_backend without send-proxy for slowdns_demux and adds 1011/1014
grep -q 'listen 1011 proxy_protocol so_keepalive=on reuseport;' "$REPO_ROOT/update.sh"
grep -q 'listen 1014 http2 proxy_protocol so_keepalive=on reuseport;' "$REPO_ROOT/update.sh"
grep -q '00-realip-cf.conf' "$REPO_ROOT/update.sh"
grep -q 'update_local_script "ws-stunnel" "/usr/local/bin/ws-stunnel" python' "$REPO_ROOT/update.sh"
grep -q '/usr/bin/custom-path --sync' "$REPO_ROOT/update.sh"
grep -q 'client_real_ip' "$REPO_ROOT/custom-path.sh"
! grep -q "sed -i 's/ send-proxy//g'" "$REPO_ROOT/update.sh"

# Test the HAProxy migration logic from update.sh on a legacy haproxy.cfg (twice for idempotency)
cat > "$TMP/haproxy.cfg" <<'EOF'
frontend http_frontend
    mode tcp
    bind *:80
    use_backend ws_backend if is_websocket
    default_backend dropbear_backend

frontend https_frontend
    bind *:443 ssl crt /etc/xray/xray.pem alpn h2,http/1.1
    mode tcp
    use_backend ws_backend if is_websocket_ssl
    use_backend ws_backend if is_http11
    use_backend grpc_backend if is_http2
    default_backend dropbear_backend

backend dropbear_backend
    mode tcp
    server dropbear_server 127.0.0.1:58080

backend ws_backend
    mode tcp
    server ws_server 127.0.0.1:1010

backend grpc_backend
    mode tcp
    server grpc_server 127.0.0.1:1013

frontend slowdns_demux
    bind 127.0.0.1:10053
    mode tcp
    use_backend ssh_backend if is_ssh
    default_backend ws_backend

backend ssh_backend
    mode tcp
    server ssh_server 127.0.0.1:22
EOF

run_migrate() {
python3 - <<'PY' "$TMP/haproxy.cfg"
import re, sys
path = sys.argv[1]
with open(path, 'r') as f:
    cfg = f.read()

cfg = re.sub(
    r'(^frontend\s+(?:http|https)_frontend[\s\S]*?)(?=^backend\s|^frontend\s|\Z)',
    lambda m: m.group(0)
        .replace('use_backend ws_backend', 'use_backend ws_proxy_backend')
        .replace('use_backend grpc_backend', 'use_backend grpc_proxy_backend'),
    cfg,
    flags=re.M,
)

cfg = re.sub(
    r'(^backend\s+ws_backend\b[\s\S]*?)(?=^backend\s|^frontend\s|\Z)',
    'backend ws_backend\n    mode tcp\n    server ws_server 127.0.0.1:1010\n\n',
    cfg,
    flags=re.M,
)

if not re.search(r'^backend\s+ws_proxy_backend\b', cfg, re.M):
    cfg += "\nbackend ws_proxy_backend\n    mode tcp\n    server ws_proxy_server 127.0.0.1:1011 send-proxy\n"
if not re.search(r'^backend\s+grpc_proxy_backend\b', cfg, re.M):
    cfg += "\nbackend grpc_proxy_backend\n    mode tcp\n    server grpc_proxy_server 127.0.0.1:1014 send-proxy\n"

with open(path, 'w') as f:
    f.write(cfg)
PY
}

run_migrate
run_migrate

# Public frontends must route to proxy backends
awk '/^frontend http_frontend/,/^frontend https_frontend/' "$TMP/haproxy.cfg" | grep -q 'use_backend ws_proxy_backend if is_websocket'
awk '/^frontend https_frontend/,/^backend /' "$TMP/haproxy.cfg" | grep -q 'use_backend ws_proxy_backend if is_websocket_ssl'
awk '/^frontend https_frontend/,/^backend /' "$TMP/haproxy.cfg" | grep -q 'use_backend grpc_proxy_backend if is_http2'

# slowdns_demux must stay on non-proxy ws_backend
awk '/^frontend slowdns_demux/,/^backend ssh_backend/' "$TMP/haproxy.cfg" | grep -q 'default_backend ws_backend'
! awk '/^backend ws_backend/,/^backend /' "$TMP/haproxy.cfg" | grep -q 'send-proxy'

# No duplicate proxy backend blocks after running twice
[ "$(grep -c '^backend ws_proxy_backend$' "$TMP/haproxy.cfg")" -eq 1 ]
[ "$(grep -c '^backend grpc_proxy_backend$' "$TMP/haproxy.cfg")" -eq 1 ]

echo "PASS: HAProxy + Nginx proxy_protocol real-IP routing preserves SlowDNS"
