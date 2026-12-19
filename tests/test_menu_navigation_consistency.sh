#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

assert_contains() {
    local file="$1" pattern="$2"
    grep -Fq -- "$pattern" "$ROOT/$file" || {
        printf 'FAIL: %s missing navigation rule: %s\n' "$file" "$pattern" >&2
        exit 1
    }
}

assert_contains menu4.sh '7) clear && printf '\''\033[3J'\'' ; cek-trafik ; menu ;;'
assert_contains menu4.sh '""|x|X) menu ;;'
assert_contains menu4.sh '*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu ;;'
assert_contains menu4.sh '*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu_features ;;'
assert_contains menu4.sh '*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu_backup_restore ;;'
assert_contains menu-ssh.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-ssh.sh '12) clear && printf '\''\033[3J'\'' ; slowdns ; menu-ssh ;;'
assert_contains menu-vmess.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-vless.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-trojan.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-socks.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-socks.sh '*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu-socks ;;'
assert_contains menu-ss.sh '0|x|X|"") clear && printf '\''\033[3J'\'' ; menu ;;'
assert_contains menu-ss.sh '*) echo -e " ${BIRed}Invalid option.${NC}" ; sleep 1 ; menu-ss ;;'
assert_contains slowdns.sh '""|x|X) return 0 ;;'
assert_contains cek-expired.sh 'if [[ -z "$restore_user" || "$restore_user" == "x" || "$restore_user" == "X" ]]; then'

for pair in 'menu-ssh.sh:menu-ssh' 'menu-vmess.sh:menu-vmess' 'menu-vless.sh:menu-vless' 'menu-trojan.sh:menu-trojan' 'menu-socks.sh:menu-socks' 'menu-ss.sh:menu-ss'; do
    file=${pair%%:*}
    parent=${pair#*:}
    if awk '/^case \\$opt in/ { dispatch=1 } !dispatch && /^[[:space:]]*menu[[:space:]]*$/ { print FNR ":" $0; found=1 } END { exit found ? 0 : 1 }' "$ROOT/$file"; then
        printf 'FAIL: %s child callbacks still invoke the main menu instead of %s\n' "$file" "$parent" >&2
        exit 1
    fi
done

printf 'PASS: mapped menu navigation returns to the parent and invalid choices stay local\n'
