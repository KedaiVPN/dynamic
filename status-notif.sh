#!/bin/bash
# Shared account status webhook notification helper (/usr/lib/status-notif.sh)

if [[ -n "${_STATUS_NOTIF_SH_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
_STATUS_NOTIF_SH_LOADED=1

_status_notif_read_kv() {
    local file="$1"
    local key="$2"
    [[ -r "$file" ]] || return 0
    awk -v k="$key" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            idx = index($0, "=")
            if (idx == 0) next
            lhs = substr($0, 1, idx - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
            if (lhs == k) {
                val = substr($0, idx + 1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
                gsub(/\r$/, "", val)
                if ((val ~ /^".*"$/) || (val ~ /^\x27.*\x27$/)) {
                    val = substr(val, 2, length(val) - 2)
                }
                print val
                exit
            }
        }
    ' "$file" 2>/dev/null
}

_status_notif_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

_status_notif_build_payload() {
    local server_domain="$1"
    local auth_key="$2"
    local username="$3"
    local protocol="$4"
    local action="$5"
    local reason="$6"
    local detail_json="${7:-}"
    [[ -z "$detail_json" ]] && detail_json='{}'
    local occurred_at="$8"

    if command -v python3 >/dev/null 2>&1; then
        python3 - "$server_domain" "$auth_key" "$username" "$protocol" "$action" "$reason" "$detail_json" "$occurred_at" <<'PY'
import json
import sys

server_domain, auth_key, username, protocol, action, reason, detail_raw, occurred_at = sys.argv[1:9]
try:
    detail = json.loads(detail_raw) if detail_raw else {}
    if not isinstance(detail, dict):
        detail = {"raw": detail}
except Exception:
    detail = {}

payload = {
    "server_domain": server_domain,
    "auth": auth_key,
    "username": username,
    "protocol": protocol,
    "action": action,
    "reason": reason,
    "detail": detail,
    "occurred_at": occurred_at,
}
print(json.dumps(payload, separators=(",", ":")))
PY
        return 0
    fi

    [[ "$detail_json" =~ ^\{.*\}$ ]] || detail_json='{}'
    printf '{"server_domain":"%s","auth":"%s","username":"%s","protocol":"%s","action":"%s","reason":"%s","detail":%s,"occurred_at":"%s"}\n' \
        "$(_status_notif_json_escape "$server_domain")" \
        "$(_status_notif_json_escape "$auth_key")" \
        "$(_status_notif_json_escape "$username")" \
        "$(_status_notif_json_escape "$protocol")" \
        "$(_status_notif_json_escape "$action")" \
        "$(_status_notif_json_escape "$reason")" \
        "$detail_json" \
        "$(_status_notif_json_escape "$occurred_at")"
}

send_account_status_notif() {
    local protocol="${1:-}"
    local username="${2:-}"
    local action="${3:-}"
    local reason="${4:-}"
    local detail_json="${5:-}"
    [[ -z "$detail_json" ]] && detail_json='{}'

    [[ "${STATUS_NOTIF_DISABLE:-0}" == "1" ]] && return 0
    [[ -n "$protocol" && -n "$username" && -n "$action" ]] || return 0

    local conf_file="${STATUS_NOTIF_CONF:-/etc/nevermore-api/status-notif.conf}"
    [[ -r "$conf_file" ]] || return 0

    local enabled webhook_url
    enabled=$(_status_notif_read_kv "$conf_file" "NOTIF_ENABLED")
    webhook_url=$(_status_notif_read_kv "$conf_file" "WEBHOOK_URL")

    [[ "$enabled" == "1" ]] || return 0
    [[ "$webhook_url" =~ ^https?://[^[:space:]]+$ ]] || return 0
    command -v curl >/dev/null 2>&1 || return 0

    local auth_file="${STATUS_NOTIF_AUTH_FILE:-/etc/nevermore-api/auth.key}"
    local domain_file="${STATUS_NOTIF_DOMAIN_FILE:-/etc/xray/domain}"
    local auth_key="" server_domain=""

    if [[ -r "$auth_file" ]]; then
        auth_key=$(tr -d ' \t\r\n' < "$auth_file" 2>/dev/null || true)
    fi
    if [[ -r "$domain_file" ]]; then
        server_domain=$(tr -d ' \t\r\n' < "$domain_file" 2>/dev/null || true)
    fi
    if [[ -z "$server_domain" ]]; then
        server_domain=$(hostname -f 2>/dev/null || hostname 2>/dev/null || true)
    fi

    [[ -n "$auth_key" ]] || return 0

    local occurred_at payload log_file
    occurred_at=$(date -Iseconds 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S%z')
    payload=$(_status_notif_build_payload "$server_domain" "$auth_key" "$username" "$protocol" "$action" "$reason" "$detail_json" "$occurred_at") || return 0
    [[ -n "$payload" ]] || return 0

    log_file="${STATUS_NOTIF_LOG:-/var/log/xray-status-notif.log}"

    if [[ "${STATUS_NOTIF_SYNC:-0}" == "1" ]]; then
        local resp http_code
        resp=$(curl -sS --connect-timeout 5 --max-time 10 \
            -w $'\n%{http_code}' \
            -X POST \
            -H "Content-Type: application/json" \
            -H "X-Server-Auth: ${auth_key}" \
            -d "$payload" \
            "$webhook_url" 2>&1)
        local rc=$?
        http_code="${resp##*$'\n'}"
        local body="${resp%$'\n'*}"
        if [[ "${STATUS_NOTIF_VERBOSE:-0}" == "1" ]]; then
            printf 'HTTP_CODE=%s\nBODY=%s\n' "$http_code" "$body"
        fi
        if [[ $rc -ne 0 ]] || ! [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [WARN] sync webhook failed rc=$rc http=$http_code proto=$protocol user=$username action=$action" >> "$log_file" 2>/dev/null || true
            return 1
        fi
        return 0
    fi

    (
        local err_code=0
        local http_code
        http_code=$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 6 \
            -X POST \
            -H "Content-Type: application/json" \
            -H "X-Server-Auth: ${auth_key}" \
            -d "$payload" \
            "$webhook_url" 2>/dev/null) || err_code=$?
        if [[ $err_code -ne 0 ]] || ! [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') [WARN] webhook failed rc=$err_code http=${http_code:-000} proto=$protocol user=$username action=$action" >> "$log_file" 2>/dev/null || true
        fi
    ) >/dev/null 2>&1 &
    return 0
}
