#!/usr/bin/env bash
set -euo pipefail

PATH_CONFIG="${PATH_CONFIG:-/etc/xray/custom-paths.conf}"
ALIAS_CONFIG="${ALIAS_CONFIG:-/etc/xray/custom-path-aliases.conf}"
NGINX_INCLUDE="${NGINX_INCLUDE:-/etc/nginx/conf.d/xray-custom-paths.inc}"
NGINX_BIN="${NGINX_BIN:-nginx}"
NGINX_RELOAD_CMD="${NGINX_RELOAD_CMD:-if command -v systemctl >/dev/null 2>&1; then if systemctl is-active --quiet nginx 2>/dev/null; then systemctl reload nginx; fi; elif command -v service >/dev/null 2>&1; then service nginx reload 2>/dev/null || true; fi}"

readonly DEFAULT_VMESS_PATH="/vmess"
readonly DEFAULT_VLESS_PATH="/vless"
readonly DEFAULT_TROJAN_PATH="/trojan-ws"

# Keep the custom-path screen consistent with Dynamic's existing menu4.sh UI.
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
IGreen='\033[0;92m'
IYellow='\033[0;93m'
IWhite='\033[0;97m'
NC='\e[0m'

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    return 1
}

protocol_defaults() {
    case "$1" in
        vmess) printf '%s|%s|%s\n' "$DEFAULT_VMESS_PATH" "/vmess" "10002" ;;
        vless) printf '%s|%s|%s\n' "$DEFAULT_VLESS_PATH" "/vless" "10001" ;;
        trojan) printf '%s|%s|%s\n' "$DEFAULT_TROJAN_PATH" "/trojan-ws" "10003" ;;
        *) fail "Unknown protocol: $1" ;;
    esac
}

validate_path() {
    local candidate="$1"
    [[ "$candidate" =~ ^/[A-Za-z0-9._-]+$ ]] || return 1

    case "$candidate" in
        /|/api|/api/monitoring/stream|/vmess|/vless|/trojan-ws|/ss-ws|/vmess-grpc|/vless-grpc|/trojan-grpc|/ss-grpc)
            return 1
            ;;
    esac
}

ensure_files() {
    mkdir -p "$(dirname "$PATH_CONFIG")" "$(dirname "$ALIAS_CONFIG")" "$(dirname "$NGINX_INCLUDE")"

    if [[ ! -f "$PATH_CONFIG" ]]; then
        cat >"$PATH_CONFIG" <<EOF
# Managed by /usr/bin/custom-path. Active paths are used for new WS accounts.
VMESS_WS_PATH="$DEFAULT_VMESS_PATH"
VLESS_WS_PATH="$DEFAULT_VLESS_PATH"
TROJAN_WS_PATH="$DEFAULT_TROJAN_PATH"
EOF
        chmod 600 "$PATH_CONFIG"
    fi

    [[ -f "$ALIAS_CONFIG" ]] || : >"$ALIAS_CONFIG"
    chmod 600 "$ALIAS_CONFIG"
    [[ -f "$NGINX_INCLUDE" ]] || : >"$NGINX_INCLUDE"
}

active_path() {
    local key="$1" fallback="$2" value
    value=$(awk -F'"' -v key="$key" '$1 == key "=" { print $2; exit }' "$PATH_CONFIG" 2>/dev/null || true)
    if validate_path "$value"; then
        printf '%s\n' "$value"
    else
        printf '%s\n' "$fallback"
    fi
}

path_is_registered_by_other_protocol() {
    local requested_protocol="$1" candidate="$2" owner
    owner=$(awk -F'|' -v path="$candidate" '$2 == path { print $1; exit }' "$ALIAS_CONFIG")
    [[ -n "$owner" && "$owner" != "$requested_protocol" ]]
}

register_alias() {
    local protocol="$1" public_path="$2" defaults internal port
    defaults=$(protocol_defaults "$protocol")
    IFS='|' read -r _ internal port <<<"$defaults"

    if path_is_registered_by_other_protocol "$protocol" "$public_path"; then
        fail "Path $public_path is already owned by another protocol"
        return
    fi

    if ! awk -F'|' -v proto="$protocol" -v path="$public_path" '$1 == proto && $2 == path { found=1 } END { exit !found }' "$ALIAS_CONFIG"; then
        printf '%s|%s|%s|%s\n' "$protocol" "$public_path" "$internal" "$port" >>"$ALIAS_CONFIG"
    fi
}

write_active_path() {
    local protocol="$1" public_path="$2" key tmp
    case "$protocol" in
        vmess) key="VMESS_WS_PATH" ;;
        vless) key="VLESS_WS_PATH" ;;
        trojan) key="TROJAN_WS_PATH" ;;
        *) fail "Unknown protocol: $protocol"; return ;;
    esac

    tmp=$(mktemp "${PATH_CONFIG}.XXXXXX")
    awk -v key="$key" -v value="$public_path" '
        BEGIN { replaced=0 }
        $0 ~ "^" key "=" { print key "=\"" value "\""; replaced=1; next }
        { print }
        END { if (!replaced) print key "=\"" value "\"" }
    ' "$PATH_CONFIG" >"$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$PATH_CONFIG"
}

render_nginx_include() {
    local tmp protocol public_path internal port escaped realip_var='$remote_addr'
    if [[ -f /etc/nginx/conf.d/00-realip-cf.conf ]] || [[ -f "$(dirname "$NGINX_INCLUDE")/00-realip-cf.conf" ]]; then
        realip_var='$client_real_ip'
    fi
    tmp=$(mktemp "${NGINX_INCLUDE}.XXXXXX")
    {
        printf '# Managed by /usr/bin/custom-path. Do not edit manually.\n'
        while IFS='|' read -r protocol public_path internal port; do
            [[ -n "$protocol" ]] || continue
            [[ "$protocol" =~ ^(vmess|vless|trojan)$ ]] || { rm -f "$tmp"; fail "Invalid protocol in alias registry"; return; }
            validate_path "$public_path" || { rm -f "$tmp"; fail "Invalid path in alias registry"; return; }
            case "$protocol:$internal:$port" in
                vmess:/vmess:10002|vless:/vless:10001|trojan:/trojan-ws:10003) ;;
                *) rm -f "$tmp"; fail "Invalid backend mapping in alias registry"; return ;;
            esac
            escaped=${public_path//./\\.}
            cat <<EOF

location ~ ^${escaped}\$ {
    rewrite ^ ${internal} break;

    proxy_redirect off;
    proxy_pass http://127.0.0.1:${port};
    proxy_http_version 1.1;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP ${realip_var};
    proxy_set_header X-Forwarded-For ${realip_var};
    proxy_read_timeout 60s;
    proxy_send_timeout 60s;
}
EOF
        done <"$ALIAS_CONFIG"
    } >"$tmp"
    chmod 644 "$tmp"
    printf '%s\n' "$tmp"
}

apply_nginx_include() {
    local candidate backup had_previous=0
    candidate=$(render_nginx_include) || return
    backup=$(mktemp "${NGINX_INCLUDE}.backup.XXXXXX")
    if [[ -f "$NGINX_INCLUDE" ]]; then
        cp "$NGINX_INCLUDE" "$backup"
        had_previous=1
    fi

    mv "$candidate" "$NGINX_INCLUDE"
    if ! "$NGINX_BIN" -t; then
        if [[ "$had_previous" -eq 1 ]]; then mv "$backup" "$NGINX_INCLUDE"; else : >"$NGINX_INCLUDE"; fi
        fail "Nginx syntax check failed; previous include was restored"
        return
    fi

    if ! bash -c "$NGINX_RELOAD_CMD"; then
        mv "$backup" "$NGINX_INCLUDE"
        fail "Nginx reload failed; previous include was restored"
        return
    fi
    rm -f "$backup"
}

set_path() {
    local protocol="$1" public_path="$2" path_backup alias_backup
    protocol_defaults "$protocol" >/dev/null || return
    validate_path "$public_path" || { fail "Path must match ^/[A-Za-z0-9._-]+$ and cannot use a reserved route"; return; }

    ensure_files
    path_backup=$(mktemp "${PATH_CONFIG}.backup.XXXXXX")
    alias_backup=$(mktemp "${ALIAS_CONFIG}.backup.XXXXXX")
    cp "$PATH_CONFIG" "$path_backup"
    cp "$ALIAS_CONFIG" "$alias_backup"

    if ! register_alias "$protocol" "$public_path" || ! write_active_path "$protocol" "$public_path" || ! apply_nginx_include; then
        mv "$path_backup" "$PATH_CONFIG"
        mv "$alias_backup" "$ALIAS_CONFIG"
        fail "Custom path was not saved because Nginx validation or reload failed"
        return
    fi

    rm -f "$path_backup" "$alias_backup"
    printf 'Active %s WebSocket path: %s\n' "$protocol" "$public_path"
}

show_paths() {
    ensure_files
    printf 'VMESS active path : %s\n' "$(active_path VMESS_WS_PATH "$DEFAULT_VMESS_PATH")"
    printf 'VLESS active path : %s\n' "$(active_path VLESS_WS_PATH "$DEFAULT_VLESS_PATH")"
    printf 'TROJAN active path: %s\n' "$(active_path TROJAN_WS_PATH "$DEFAULT_TROJAN_PATH")"
}

sync_paths() {
    ensure_files
    apply_nginx_include
}

list_aliases() {
    ensure_files
    if [[ -s "$ALIAS_CONFIG" ]]; then
        column -t -s '|' "$ALIAS_CONFIG" 2>/dev/null || cat "$ALIAS_CONFIG"
    else
        echo 'No custom aliases configured.'
    fi
}

box_top() { echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"; }
box_separator() { echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"; }
box_bottom() { echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"; }

# One renderer owns every inner line. The fixed 58-cell content area prevents
# the right border from shifting on mobile terminals.
box_line() {
    printf '%b ║%b%-58s%b║%b\n' "$BIRed" "$BIWhite" "$1" "$BIRed" "$NC"
}

box_default_path_line() {
    local protocol="$1" path="$2" label_padding spaces
    # Protocol labels use a fixed six-cell column; ANSI colors never affect padding.
    label_padding=$((6 - ${#protocol}))
    spaces=$((58 - 3 - 6 - 3 - ${#path}))
    printf '%b ║   %b%s%*s%b : %b%s%*s%b║%b\n' \
        "$BIRed" "$BIGreen" "$protocol" "$label_padding" '' "$BIWhite" "$BICyan" "$path" "$spaces" '' "$BIRed" "$NC"
}

print_default_paths_panel() {
    # Static display only; it intentionally does not reveal or mutate active aliases.
    box_separator
    box_line "                       DEFAULT PATH"
    box_default_path_line "VMESS" "/vmess"
    box_default_path_line "VLESS" "/vless"
    box_default_path_line "TROJAN" "/trojan-ws"
}

print_custom_path_menu() {
    clear && printf '\033[3J'
    box_top
    box_line "                    > CUSTOM PATH <"
    print_default_paths_panel
    box_separator
    box_line "   [01] EDIT PATH VMESS      [03] EDIT PATH TROJAN"
    box_line "   [02] EDIT PATH VLESS      [04] LIST CUSTOM PATH"
    box_line ""
    box_line "   [ x] BACK TO FEATURES"
    box_bottom
    echo
}

print_aliases_panel() {
    clear && printf '\033[3J'
    box_top
    box_line "                  > CUSTOM PATH LIST <"
    box_separator
    if [[ -s "$ALIAS_CONFIG" ]]; then
        while IFS='|' read -r protocol public_path internal_path port; do
            [[ -n "$protocol" ]] || continue
            box_line "   ${protocol^^} : ${public_path} > ${internal_path}"
        done < "$ALIAS_CONFIG"
    else
        box_line "             NO CUSTOM PATH CONFIGURED"
    fi
    box_bottom
    echo
}

interactive_menu() {
    local choice protocol path
    while true; do
        ensure_files
        print_custom_path_menu
        read -r -p "$(echo -e " ${BIWhite}Select menu${BIRed} : ${NC}")" choice
        case "$choice" in
            1) protocol=vmess ;;
            2) protocol=vless ;;
            3) protocol=trojan ;;
            4) print_aliases_panel; read -r -p ' Press Enter to return...'; continue ;;
            x|X) return ;;
            *) echo -e "${BIYellow} Invalid menu.${NC}"; sleep 1; continue ;;
        esac

        box_top
        box_line "   EDIT ${protocol^^} PATH"
        box_bottom
        read -r -p "$(echo -e " ${BIWhite}New path${BIRed} [${BICyan}/${protocol}-lea${BIRed}]${BIWhite} : ${NC}")" path
        if set_path "$protocol" "$path"; then
            echo -e "${IGreen} Path saved. New ${protocol^^} accounts will use ${path}.${NC}"
        else
            echo -e "${BIYellow} Path was not changed. Check the error above.${NC}"
        fi
        read -r -p ' Press Enter to return...'
    done
}

case "${1:-}" in
    --validate-path)
        [[ $# -eq 2 ]] || exit 2
        validate_path "$2"
        ;;
    --set)
        [[ $# -eq 3 ]] || exit 2
        set_path "$2" "$3"
        ;;
    --show)
        show_paths
        ;;
    --list)
        list_aliases
        ;;
    --sync)
        sync_paths
        ;;
    '')
        interactive_menu
        ;;
    *)
        echo "Usage: $0 [--validate-path PATH | --set vmess|vless|trojan PATH | --show | --list | --sync]" >&2
        exit 2
        ;;
esac
