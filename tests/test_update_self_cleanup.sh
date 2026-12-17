#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPDATE_SH="$REPO_ROOT/update.sh"

bash -n "$UPDATE_SH"

# 1. Verify UPDATE_SCRIPT_PATH is captured before any cd command
capture_line=$(grep -n '^UPDATE_SCRIPT_PATH=""' "$UPDATE_SH" | head -n1 | cut -d: -f1)
cd_line=$(grep -n '^cd /etc/nevermore-api/node' "$UPDATE_SH" | head -n1 | cut -d: -f1)
cleanup_call_line=$(grep -n '^cleanup_downloaded_update_script$' "$UPDATE_SH" | tail -n1 | cut -d: -f1)

if [ -z "$capture_line" ] || [ -z "$cd_line" ] || [ -z "$cleanup_call_line" ]; then
    echo "FAIL: missing capture_line ($capture_line), cd_line ($cd_line), or cleanup_call_line ($cleanup_call_line)" >&2
    exit 1
fi
if [ "$capture_line" -ge "$cd_line" ]; then
    echo "FAIL: UPDATE_SCRIPT_PATH must be captured before cd /etc/nevermore-api/node" >&2
    exit 1
fi
if [ "$cleanup_call_line" -le "$cd_line" ]; then
    echo "FAIL: cleanup_downloaded_update_script must run at the end of update.sh" >&2
    exit 1
fi

TMP_BASE="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${TMP_BASE}/test-update-cleanup.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Extract capture snippet and cleanup function directly from update.sh
CAPTURE_SNIPPET="$(sed -n '/^UPDATE_SCRIPT_PATH=""/,/^fi$/p' "$UPDATE_SH")"
CLEANUP_FN="$(sed -n '/^cleanup_downloaded_update_script() {/,/^}$/p' "$UPDATE_SH")"

# Scenario 1: ./update.sh invoked in subdir, then script cd's elsewhere before finishing
mkdir -p "$WORK/run1" "$WORK/other"
cat > "$WORK/run1/update.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
${CAPTURE_SNIPPET}
${CLEANUP_FN}
cd "$WORK/other"
cleanup_downloaded_update_script "\$UPDATE_SCRIPT_PATH" "$WORK/nonexistent-root/update.sh"
EOF
chmod +x "$WORK/run1/update.sh"
(cd "$WORK/run1" && ./update.sh)
if [ -e "$WORK/run1/update.sh" ]; then
    echo "FAIL: Scenario 1 did not remove ./update.sh after cd" >&2
    exit 1
fi

# Scenario 2: installed /usr/bin/update style name must NOT delete itself, but cleans simulated /root/update.sh
mkdir -p "$WORK/usr_bin" "$WORK/fake_root"
touch "$WORK/fake_root/update.sh"
cat > "$WORK/usr_bin/update" <<EOF
#!/usr/bin/env bash
set -euo pipefail
${CAPTURE_SNIPPET}
${CLEANUP_FN}
cd "$WORK/other"
cleanup_downloaded_update_script "\$UPDATE_SCRIPT_PATH" "$WORK/fake_root/update.sh"
EOF
chmod +x "$WORK/usr_bin/update"
"$WORK/usr_bin/update"
if [ ! -f "$WORK/usr_bin/update" ]; then
    echo "FAIL: Scenario 2 deleted installed update binary" >&2
    exit 1
fi
if [ -e "$WORK/fake_root/update.sh" ]; then
    echo "FAIL: Scenario 2 did not remove leftover /root/update.sh" >&2
    exit 1
fi

# Scenario 3: update.sh inside a git repo must NOT be deleted
mkdir -p "$WORK/git_repo/.git"
cat > "$WORK/git_repo/update.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
${CAPTURE_SNIPPET}
${CLEANUP_FN}
cleanup_downloaded_update_script "\$UPDATE_SCRIPT_PATH" "$WORK/nonexistent-root/update.sh"
EOF
chmod +x "$WORK/git_repo/update.sh"
(cd "$WORK/git_repo" && ./update.sh)
if [ ! -f "$WORK/git_repo/update.sh" ]; then
    echo "FAIL: Scenario 3 deleted update.sh inside a git repo" >&2
    exit 1
fi

# Scenario 4: bash /abs/path/update.sh removes itself
mkdir -p "$WORK/abs_run"
cat > "$WORK/abs_run/update.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
${CAPTURE_SNIPPET}
${CLEANUP_FN}
cd "$WORK/other"
cleanup_downloaded_update_script "\$UPDATE_SCRIPT_PATH" "$WORK/nonexistent-root/update.sh"
EOF
bash "$WORK/abs_run/update.sh"
if [ -e "$WORK/abs_run/update.sh" ]; then
    echo "FAIL: Scenario 4 did not remove bash /abs/path/update.sh" >&2
    exit 1
fi

echo "PASS: update.sh self-cleanup behavior verified"
