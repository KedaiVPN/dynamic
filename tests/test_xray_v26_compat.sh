#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 1. Verify ins-xray.sh pins Xray v26.11.9 and sets trustedXForwardedFor on all 8 proxy inbounds
grep -Fq 'latest_version="v26.11.9"' "$ROOT/ins-xray.sh"
grep -Fq 'TARGET_XRAY_VERSION="v26.11.9"' "$ROOT/update.sh"

python3 - <<'PY' "$ROOT/ins-xray.sh" "$TMP/fresh_config.json"
import json
import re
import sys
import uuid

with open(sys.argv[1], "r", encoding="utf-8") as f:
    src = f.read()

start = src.index("cat <<EOF> /etc/xray/config.json\n") + len("cat <<EOF> /etc/xray/config.json\n")
end = src.index("\nEOF\n", start)
cfg_raw = src[start:end].replace("${uuid}", str(uuid.uuid4()))

with open(sys.argv[2], "w", encoding="utf-8") as f:
    f.write(cfg_raw)

# Strip Xray # comments to validate JSON syntax
cleaned = re.sub(r"^\s*#.*$", "", cfg_raw, flags=re.M)
parsed = json.loads(cleaned)

proxy_inbounds = [ib for ib in parsed["inbounds"] if ib.get("protocol") != "dokodemo-door"]
assert len(proxy_inbounds) == 8, f"Expected 8 proxy inbounds, got {len(proxy_inbounds)}"
for ib in proxy_inbounds:
    xff = ib.get("streamSettings", {}).get("sockopt", {}).get("trustedXForwardedFor")
    assert xff == ["X-Forwarded-For"], f"Missing trustedXForwardedFor on inbound port {ib.get('port')}: {xff}"

assert parsed["policy"]["levels"]["0"]["statsUserOnline"] is True
assert "HandlerService" in parsed["api"]["services"]
assert "StatsService" in parsed["api"]["services"]
tags = {ib.get("port"): ib.get("tag") for ib in proxy_inbounds}
assert tags == {
    10001: "vless-ws",
    10002: "vmess-ws",
    10003: "trojan-ws",
    10004: "ss-ws",
    10005: "vless-grpc",
    10006: "vmess-grpc",
    10007: "trojan-grpc",
    10008: "ss-grpc",
}, f"Unexpected inbound tags: {tags}"
PY

# 2. Simulate legacy v24 config.json (with active user # markers and without statsUserOnline / trustedXForwardedFor)
cat > "$TMP/legacy_config.json" <<'EOF'
{
  "inbounds": [
    {
      "listen": "127.0.0.1",
      "port": 10085,
      "protocol": "dokodemo-door",
      "settings": { "address": "127.0.0.1" },
      "tag": "api"
    },
    {
      "listen": "127.0.0.1",
      "port": 10001,
      "protocol": "vless",
      "settings": {
        "decryption": "none",
        "clients": [
          {
            "id": "11111111-1111-4111-8111-111111111111"
#vless
#vls bob 2026-12-31
},{"id": "22222222-2222-4222-8222-222222222222","email": "bob"
          }
        ]
      },
      "streamSettings": {
        "network": "ws",
        "wsSettings": {
          "path": "/vless"
        }
      }
    },
    {
      "listen": "127.0.0.1",
      "port": 10002,
      "protocol": "vmess",
      "settings": {
        "clients": [
          {
            "id": "11111111-1111-4111-8111-111111111111",
            "alterId": 0
#vmess
#vms alice 2026-12-31
},{"id": "33333333-3333-4333-8333-333333333333","alterId": 0,"email": "alice"
          }
        ]
      },
      "streamSettings": {
        "network": "ws",
        "wsSettings": {
          "path": "/vmess"
        },
        "sockopt": {
          "tcpFastOpen": true
        }
      }
    },
    {
      "listen": "127.0.0.1",
      "port": 10007,
      "protocol": "trojan",
      "settings": {
        "decryption": "none",
        "clients": [
          {
            "password": "11111111-1111-4111-8111-111111111111"
#trojangrpc
#trg carol 2026-12-31
},{"password": "44444444-4444-4444-8444-444444444444","email": "carol"
          }
        ]
      },
      "streamSettings": {
        "network": "grpc",
        "grpcSettings": {
          "serviceName": "trojan-grpc"
        }
      }
    }
  ],
  "api": {
    "services": [
      "StatsService"
    ],
    "tag": "api"
  },
  "policy": {
    "levels": {
      "0": {
        "statsUserDownlink": true,
        "statsUserUplink": true
      }
    }
  }
}
EOF

# Extract the exact python migration block from update.sh and run it twice (idempotency check)
python3 - <<'PY' "$ROOT/update.sh" "$TMP/migrator.py"
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    src = f.read()
marker = "python3 - <<'PY' /etc/xray/config.json 2>/dev/null || py_rc=$?\n"
start = src.index(marker) + len(marker)
end = src.index("\nPY\n", start)
with open(sys.argv[2], "w", encoding="utf-8") as f:
    f.write(src[start:end])
PY

rc=0
python3 "$TMP/migrator.py" "$TMP/legacy_config.json" || rc=$?
if [[ "$rc" -ne 10 ]]; then
    echo "FAIL: expected exit code 10 on first migration, got $rc" >&2
    exit 1
fi

# Second run must report 0 (idempotent, no further changes)
rc2=0
python3 "$TMP/migrator.py" "$TMP/legacy_config.json" || rc2=$?
if [[ "$rc2" -ne 0 ]]; then
    echo "FAIL: expected exit code 0 on second migration run, got $rc2" >&2
    exit 1
fi

python3 - <<'PY' "$TMP/legacy_config.json"
import json
import re
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    txt = f.read()

for marker in ("#vless", "#vls bob 2026-12-31", "#vmess", "#vms alice 2026-12-31", "#trojangrpc", "#trg carol 2026-12-31"):
    assert marker in txt, f"Marker lost during migration: {marker}"

cleaned = re.sub(r"^\s*#.*$", "", txt, flags=re.M)
parsed = json.loads(cleaned)

assert parsed["policy"]["levels"]["0"]["statsUserOnline"] is True
assert "HandlerService" in parsed["api"]["services"]
assert "StatsService" in parsed["api"]["services"]
expected_tags = {10001: "vless-ws", 10002: "vmess-ws", 10007: "trojan-grpc"}
for ib in parsed["inbounds"]:
    if ib.get("protocol") == "dokodemo-door":
        continue
    assert ib.get("tag") == expected_tags[ib["port"]], f"Bad migrated tag on {ib['port']}: {ib.get('tag')}"
    sock = ib["streamSettings"]["sockopt"]
    assert sock["trustedXForwardedFor"] == ["X-Forwarded-For"]
assert parsed["inbounds"][2]["streamSettings"]["sockopt"]["tcpFastOpen"] is True
PY

# 3. Verify update.sh validates new binary via `run -test` before replacing binary and supports both arches
grep -Fq 'run -test -config /etc/xray/config.json' "$ROOT/update.sh"
grep -Fq 'Xray-linux-64.zip' "$ROOT/update.sh"
grep -Fq 'Xray-linux-arm64-v8a.zip' "$ROOT/update.sh"

echo "PASS: Xray v26 configuration compatibility and migration"
