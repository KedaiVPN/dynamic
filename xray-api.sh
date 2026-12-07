#!/usr/bin/env bash
# Shared Xray HandlerService API helpers (hot-add/remove clients without global restart).

_xray_api_bin() {
    local candidate="${XRAY_BINARY:-}"
    if [[ -n "$candidate" && -x "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi
    candidate=$(command -v xray 2>/dev/null || true)
    if [[ -n "$candidate" && -x "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi
    if [[ -x /usr/local/bin/xray ]]; then
        printf '%s\n' "/usr/local/bin/xray"
        return 0
    fi
    return 1
}

_xray_api_norm_proto() {
    case "${1:-}" in
        vmess|vless|trojan|shadowsocks)
            printf '%s\n' "$1"
            return 0
            ;;
        ssws)
            printf '%s\n' "shadowsocks"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

_xray_api_inbounds_for_proto() {
    local raw_proto="$1"
    local norm_proto cfg_path
    norm_proto=$(_xray_api_norm_proto "$raw_proto") || return 1
    cfg_path="${XRAY_CONFIG:-/etc/xray/config.json}"
    [[ -r "$cfg_path" ]] || return 1

    python3 - "$cfg_path" "$norm_proto" <<'PY' 2>/dev/null
import json
import re
import sys

cfg_path, norm_proto = sys.argv[1], sys.argv[2]
with open(cfg_path, "r", errors="replace") as f:
    raw = f.read()

cleaned = re.sub(r"^\s*#.*$", "", raw, flags=re.M)
data = json.loads(cleaned)
services = (data.get("api") or {}).get("services") or []
if "HandlerService" not in services:
    sys.exit(1)

rows = []
for ib in data.get("inbounds") or []:
    if not isinstance(ib, dict):
        continue
    if ib.get("protocol") != norm_proto:
        continue
    tag = str(ib.get("tag") or "").strip()
    port = ib.get("port")
    if not tag or not isinstance(port, int) or port <= 0:
        continue
    listen = str(ib.get("listen") or "").strip()
    rows.append(f"{tag}|{port}|{listen}")

if not rows:
    sys.exit(1)
for r in rows:
    print(r)
PY
}

xray_api_has_handler() {
    local proto="$1"
    [[ "${XRAY_API_HOT_RELOAD:-1}" == "0" ]] && return 1
    [[ "${XRAY_DISABLE_ONLINE_API:-0}" == "1" ]] && return 1
    local xray_bin inbounds_raw first_tag out rc
    xray_bin=$(_xray_api_bin) || return 1
    inbounds_raw=$(_xray_api_inbounds_for_proto "$proto") || return 1
    first_tag="${inbounds_raw%%|*}"
    [[ -n "$first_tag" ]] || return 1

    rc=0
    out=$("$xray_bin" api inbounduser --server="${XRAY_API_SERVER:-127.0.0.1:10085}" -tag="$first_tag" 2>&1) || rc=$?
    if (( rc != 0 )); then
        return 1
    fi
    if grep -qiE 'rpc error:|failed to get handler|connection refused|unknown service|context deadline' <<< "$out"; then
        return 1
    fi
    return 0
}

xray_api_add_user() {
    local proto="$1" user="$2" uuid="$3" method="${4:-aes-128-gcm}"
    [[ "${XRAY_API_HOT_RELOAD:-1}" == "0" ]] && return 1
    [[ "${XRAY_DISABLE_ONLINE_API:-0}" == "1" ]] && return 1
    [[ -n "$proto" && -n "$user" && -n "$uuid" ]] || return 1

    local xray_bin norm_proto inbounds_raw tmp_json out rc tag_count
    xray_bin=$(_xray_api_bin) || return 1
    norm_proto=$(_xray_api_norm_proto "$proto") || return 1
    inbounds_raw=$(_xray_api_inbounds_for_proto "$norm_proto") || return 1

    tmp_json=$(mktemp --suffix=.json "${TMPDIR:-/tmp}/xray-api-adu.XXXXXX" 2>/dev/null || mktemp "${TMPDIR:-/tmp}/xray-api-adu.XXXXXX") || return 1

    tag_count=$(python3 - "$norm_proto" "$user" "$uuid" "$method" "$tmp_json" "$inbounds_raw" <<'PY' 2>/dev/null
import json
import sys

norm_proto, user, uuid_val, method, out_path, inbounds_raw = sys.argv[1:7]
inbounds = []
for line in inbounds_raw.splitlines():
    line = line.strip()
    if not line:
        continue
    tag, port_s, listen = (line.split("|", 2) + ["", ""])[:3]
    if norm_proto == "vmess":
        settings = {"clients": [{"id": uuid_val, "alterId": 0, "email": user}]}
    elif norm_proto == "vless":
        settings = {"decryption": "none", "clients": [{"id": uuid_val, "email": user}]}
    elif norm_proto == "trojan":
        settings = {"clients": [{"password": uuid_val, "email": user}]}
    elif norm_proto == "shadowsocks":
        settings = {"network": "tcp,udp", "clients": [{"method": method or "aes-128-gcm", "password": uuid_val, "email": user}]}
    else:
        sys.exit(1)

    entry = {
        "port": int(port_s),
        "protocol": norm_proto,
        "tag": tag,
        "settings": settings,
    }
    if listen:
        entry["listen"] = listen
    inbounds.append(entry)

if not inbounds:
    sys.exit(1)

with open(out_path, "w") as f:
    json.dump({"inbounds": inbounds}, f)
print(len(inbounds))
PY
    ) || {
        rm -f "$tmp_json"
        return 1
    }

    rc=0
    out=$("$xray_bin" api adu --server="${XRAY_API_SERVER:-127.0.0.1:10085}" "$tmp_json" 2>&1) || rc=$?
    rm -f "$tmp_json"

    python3 - "$rc" "$tag_count" "$out" <<'PY' 2>/dev/null
import re
import sys

rc = int(sys.argv[1])
tag_count = int(sys.argv[2])
out = sys.argv[3]

if re.search(r'failed to build config|failed to get handler|connection refused|unknown service|context deadline', out, re.I):
    sys.exit(1)

for line in out.splitlines():
    if "rpc error:" in line.lower() and "already exists" not in line.lower():
        sys.exit(1)

ok_cnt = len(re.findall(r'result:\s*ok', out, re.I))
exists_cnt = len(re.findall(r'already exists', out, re.I))

if rc != 0 and exists_cnt == 0:
    sys.exit(1)

if ok_cnt + exists_cnt < tag_count:
    sys.exit(1)
sys.exit(0)
PY
}

xray_api_remove_user() {
    local proto="$1" user="$2"
    [[ "${XRAY_API_HOT_RELOAD:-1}" == "0" ]] && return 1
    [[ "${XRAY_DISABLE_ONLINE_API:-0}" == "1" ]] && return 1
    [[ -n "$proto" && -n "$user" ]] || return 1

    local xray_bin inbounds_raw line tag out rc handled=0
    xray_bin=$(_xray_api_bin) || return 1
    inbounds_raw=$(_xray_api_inbounds_for_proto "$proto") || return 1

    while IFS='|' read -r tag _ _; do
        [[ -n "$tag" ]] || continue
        rc=0
        out=$("$xray_bin" api rmu --server="${XRAY_API_SERVER:-127.0.0.1:10085}" -tag="$tag" "$user" 2>&1) || rc=$?

        if grep -qiE 'failed to get handler|connection refused|unknown service|context deadline' <<< "$out"; then
            return 1
        fi
        if grep -qE 'Removed [1-9][0-9]* user\(s\)' <<< "$out"; then
            handled=$((handled + 1))
        elif grep -qiE 'User .* not found' <<< "$out"; then
            handled=$((handled + 1))
        else
            return 1
        fi
        if (( rc != 0 )) && ! grep -qiE 'User .* not found' <<< "$out"; then
            return 1
        fi
    done <<< "$inbounds_raw"

    (( handled > 0 ))
}

xray_sync_user_add() {
    local proto="$1" user="$2" uuid="$3" method="${4:-aes-128-gcm}"
    if xray_api_add_user "$proto" "$user" "$uuid" "$method"; then
        return 0
    fi
    systemctl restart xray >/dev/null 2>&1 || true
    return 0
}

xray_sync_user_remove() {
    local proto="$1" user="$2"
    if xray_api_remove_user "$proto" "$user"; then
        return 0
    fi
    systemctl restart xray >/dev/null 2>&1 || true
    return 0
}

xray_sync_slowdns_add() {
    local user="$1" uuid="$2"
    if xray_api_add_user vmess "$user" "$uuid" && xray_api_add_user vless "$user" "$uuid"; then
        return 0
    fi
    systemctl restart xray >/dev/null 2>&1 || true
    return 0
}

xray_sync_slowdns_remove() {
    local user="$1"
    if xray_api_remove_user vmess "$user" && xray_api_remove_user vless "$user"; then
        return 0
    fi
    systemctl restart xray >/dev/null 2>&1 || true
    return 0
}

xray_sync_renew() {
    local proto="$1" user="$2" uuid="${3:-}" was_locked="${4:-0}"
    if [[ "$was_locked" == "1" && -n "$uuid" ]]; then
        xray_sync_user_add "$proto" "$user" "$uuid"
        return 0
    fi
    if xray_api_has_handler "$proto"; then
        return 0
    fi
    systemctl restart xray >/dev/null 2>&1 || true
    return 0
}
