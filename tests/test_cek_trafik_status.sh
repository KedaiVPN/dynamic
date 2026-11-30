#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/limit"

cat > "$TMP/mock-xray" <<'EOF'
#!/usr/bin/env bash
echo '    "value": "1073741824"'
EOF
chmod +x "$TMP/mock-xray"

cat > "$TMP/limit/vmess" <<'EOF'
vm_ok 11111111-1111-1111-1111-111111111111 2027-01-01 100 0
vm_quota 22222222-2222-2222-2222-222222222222 2027-01-01 50 0
EOF

cat > "$TMP/limit/vless" <<'EOF'
vl_ip 33333333-3333-3333-3333-333333333333 2027-01-01 200 0
EOF

cat > "$TMP/limit/trojan" <<'EOF'
tr_both 44444444-4444-4444-4444-444444444444 2027-01-01 300 0
EOF

printf 'vm_quota 22222222-2222-2222-2222-222222222222 2027-01-01 50 0\n' > "$TMP/limit/lock-vmess"
printf 'vl_ip 33333333-3333-3333-3333-333333333333 2027-01-01 1795965241\n' > "$TMP/limit/iplock-vless"
printf 'tr_both 44444444-4444-4444-4444-444444444444 2027-01-01 300 0\n' > "$TMP/limit/lock-trojan"
printf 'tr_both 44444444-4444-4444-4444-444444444444 2027-01-01 1795965241\n' > "$TMP/limit/iplock-trojan"

OUT=$(TERM=xterm XRAY_LIMIT_DIR="$TMP/limit" XRAY_BIN="$TMP/mock-xray" bash "$REPO_ROOT/cek-trafik.sh")
PLAIN=$(printf '%s\n' "$OUT" | sed -r 's/\x1b\[[0-9;]*[a-zA-Z]//g')

echo "$PLAIN" | grep -Eq 'vm_ok[[:space:]]+2\.00GB[[:space:]]+100GB[[:space:]]+UNLOCKED' || {
    echo "FAIL: expected UNLOCKED for vm_ok"
    echo "$PLAIN"
    exit 1
}

echo "$PLAIN" | grep -Eq 'vm_quota[[:space:]]+2\.00GB[[:space:]]+50GB[[:space:]]+LOCKED \(Quota\)' || {
    echo "FAIL: expected LOCKED (Quota) for vm_quota"
    echo "$PLAIN"
    exit 1
}

echo "$PLAIN" | grep -Eq 'vl_ip[[:space:]]+2\.00GB[[:space:]]+200GB[[:space:]]+LOCKED \(IP\)' || {
    echo "FAIL: expected LOCKED (IP) for vl_ip"
    echo "$PLAIN"
    exit 1
}

echo "$PLAIN" | grep -Eq 'tr_both[[:space:]]+2\.00GB[[:space:]]+300GB[[:space:]]+LOCKED \(Q\+IP\)' || {
    echo "FAIL: expected LOCKED (Q+IP) for tr_both"
    echo "$PLAIN"
    exit 1
}

python3 - "$PLAIN" <<'PY'
import sys
lines = sys.argv[1].splitlines()
box_lines = [l for l in lines if l.startswith(" ╔") or l.startswith(" ╠") or l.startswith(" ║") or l.startswith(" ╚")]
assert box_lines, "No box lines found"
widths = {len(l) for l in box_lines}
assert widths == {61}, f"Misaligned box widths: {widths}\n" + "\n".join(f"{len(l)}: {l}" for l in box_lines)
PY

echo "PASS: test_cek_trafik_status"
