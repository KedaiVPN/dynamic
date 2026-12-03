#!/usr/bin/env bash
# Canonical account expiry: Unix seconds in expired-users.db; dates are metadata.

account_expiry_lookup() {
    local user="$1" protocol="$2" fallback="${3:-}" raw ts
    raw=$(awk -v u="$user" -v p="$protocol" '$1==u && $2==p { $1=""; $2=""; sub(/^ +/, ""); value=$0 } END {print value}' "${EXP_DB:-/etc/expired-users.db}" 2>/dev/null)
    if [[ "$raw" =~ ^[0-9]{1,12}$ ]]; then
        printf '%s\n' "$((10#$raw))"; return
    fi
    if [[ -n "$raw" ]]; then
        ts=$(date -d "$raw" +%s 2>/dev/null) && { printf '%s\n' "$ts"; return; }
    fi
    [[ -n "$fallback" && "$fallback" != *never* ]] || return 1
    date -d "$fallback" +%s 2>/dev/null
}

account_expiry_target() {
    local input="$1" current="${2:-0}" now="${3:-$(date +%s)}" value
    [[ "$current" =~ ^[0-9]+$ ]] || current=0
    if [[ "$input" =~ ^[0-9]+$ ]]; then
        if [[ ${#input} -eq 13 ]]; then
            value=$((10#$input / 1000))
        elif [[ ${#input} -eq 10 ]]; then
            value=$((10#$input))
        elif [[ ${#input} -lt 10 ]]; then
            value=$((10#$input))
            (( value > 0 && value <= 36500 )) || return 1
            (( current > now )) || current=$now
            value=$((current + value * 86400))
        else
            return 1
        fi
    else
        value=$(date -d "$input" +%s 2>/dev/null) || return 1
    fi
    [[ "$value" =~ ^[0-9]+$ ]] && (( value > now )) || return 1
    date -d "@$value" +%s 2>/dev/null
}

account_expiry_fields() {
    local ts="$1"
    EXPIRY_DATE=$(date -d "@$ts" +%F) || return 1
    EXPIRY_AT=$(date -d "@$ts" '+%Y-%m-%dT%H:%M:%S%:z') || return 1
    EXPIRY_DISPLAY=$(date -d "@$ts" '+%d %b %Y %H:%M %Z') || return 1
    # shadow stores UTC days, not local time: fail-safe MUST be after exact expiry.
    EXPIRY_OS_DATE=$(date -u -d "@$(( (ts / 86400 + 1) * 86400 ))" +%F)
    EXPIRY_JSON="\"expired_timestamp\": $ts, \"expired_at\": \"$EXPIRY_AT\", \"expired_display\": \"$EXPIRY_DISPLAY\""
}

account_expiry_store() {
    local user="$1" ts="$2"; shift 2
    local db="${EXP_DB:-/etc/expired-users.db}" tmp protocol fd
    mkdir -p "$(dirname "$db")" || return 1
    exec {fd}>"${db}.lock" || return 1
    flock -x "$fd" || { exec {fd}>&-; return 1; }
    tmp=$(mktemp "${db}.tmp.XXXXXX") || { exec {fd}>&-; return 1; }
    if [[ -f "$db" ]] && ! cat "$db" > "$tmp"; then
        rm -f "$tmp"; exec {fd}>&-; return 1
    fi
    for protocol in "$@"; do
        local filtered
        filtered=$(awk -v u="$user" -v p="$protocol" '!($1==u && $2==p)' "$tmp") || { rm -f "$tmp"; exec {fd}>&-; return 1; }
        if ! { printf '%s\n' "$filtered" > "$tmp" && printf '%s %s %s\n' "$user" "$protocol" "$ts" >> "$tmp"; }; then
            rm -f "$tmp"; exec {fd}>&-; return 1
        fi
    done
    chmod 600 "$tmp" || { rm -f "$tmp"; exec {fd}>&-; return 1; }
    mv -f "$tmp" "$db" || { rm -f "$tmp"; exec {fd}>&-; return 1; }
    exec {fd}>&-
}

account_expiry_status_fields() {
    local ts
    if ts=$(account_expiry_lookup "$1" "$2" "${3:-}") && account_expiry_fields "$ts"; then
        return 0
    fi
    EXPIRY_JSON='"expired_timestamp": null, "expired_at": null, "expired_display": null'
}
