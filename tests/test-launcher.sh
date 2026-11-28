#!/usr/bin/env bash
# Automated tests for ATW launcher, dependencies, layout, spaces, Neovim remote open, and Git safety.

set -euo pipefail
# shellcheck source=test_helper.sh
source "$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

printf '=== Running test-launcher.sh ===\n'

# 1. `atw doctor` with full mock toolset vs missing required dependency
setup_test_sandbox
doc_out="$(bash "$ATW_BIN_UNDER_TEST" doctor --strict)"
assert_contains "$doc_out" "All required and recommended tools are installed" "doctor --strict passes when all tools exist"
assert_contains "$doc_out" "--continue (resume latest)       : supported" "doctor verifies agy --continue flag"
assert_contains "$doc_out" "--resume / --conversation <id>   : supported" "doctor verifies agy --resume flag"

# Missing required tmux fails gracefully
set +e
missing_out="$(ATW_BIN_TMUX=/nonexistent/tmux bash "$ATW_BIN_UNDER_TEST" doctor 2>&1)"
missing_rc=$?
open_fail_out="$(ATW_BIN_TMUX=/nonexistent/tmux bash "$ATW_BIN_UNDER_TEST" open "$HOME" 2>&1)"
open_fail_rc=$?
set -e
assert_eq "1" "$missing_rc" "doctor returns non-zero when required tmux is missing"
assert_contains "$missing_out" "[MISS]" "doctor highlights missing required binary"
assert_eq "1" "$open_fail_rc" "atw open fails gracefully when tmux is missing"

# Non-existent project path fails gracefully
set +e
bad_dir_out="$(bash "$ATW_BIN_UNDER_TEST" open "${TEST_SANDBOX}/does-not-exist" 2>&1)"
bad_dir_rc=$?
set -e
assert_eq "1" "$bad_dir_rc" "atw open fails gracefully on missing directory"
assert_contains "$bad_dir_out" "Project directory does not exist" "clear error message on missing directory"

# 2. Project path containing spaces + Git repository with uncommitted changes
SPACE_REPO="${TEST_SANDBOX}/My Cool Projects/client app"
mkdir -p "$SPACE_REPO"
git -C "$SPACE_REPO" init -q
git -C "$SPACE_REPO" config user.email "dev@example.com"
git -C "$SPACE_REPO" config user.name "Developer"
printf 'initial\n' > "${SPACE_REPO}/README.md"
git -C "$SPACE_REPO" add README.md
git -C "$SPACE_REPO" commit -q -m "init"

# Create staged, unstaged, and untracked changes (Checklist #14)
printf 'initial\nunstaged edit\n' > "${SPACE_REPO}/README.md"
printf 'staged file\n' > "${SPACE_REPO}/staged.txt"
git -C "$SPACE_REPO" add staged.txt
printf 'untracked scratch\n' > "${SPACE_REPO}/notes.txt"
git_before="$(git -C "$SPACE_REPO" status --porcelain=v1)"

ATW_TERM_COLS=140 ATW_TERM_LINES=40 ATW_FORCE_ATTACH=1 \
  bash "$ATW_BIN_UNDER_TEST" open "$SPACE_REPO" >/dev/null

sess_count="$(tmux_state_query 'len(st["sessions"])')"
assert_eq "1" "$sess_count" "atw open creates exactly 1 tmux session"

sess_name="$(tmux_state_query 'list(st["sessions"].keys())[0]')"
assert_contains "$sess_name" "atw-client-app-" "session name sanitizes spaces and appends hash"

win_names="$(tmux_state_query '[w["name"] for w in st["sessions"]["'"$sess_name"'"]["windows"]]')"
assert_eq '["workspace", "editor", "shell"]' "$win_names" "creates workspace, editor, and shell windows"

ws_roles="$(tmux_state_query '[p["options"].get("@atw_role") for p in st["sessions"]["'"$sess_name"'"]["windows"][0]["panes"]]')"
assert_eq '["files", "agent", "git"]' "$ws_roles" "workspace window has files, agent, and git panes"

# Verify every pane opened in the exact canonical directory (Checklist #5 & #6)
all_cwds_match="$(tmux_state_query 'all(p["cwd"] == "'"$(cd "$SPACE_REPO" && pwd -P)"'" for w in st["sessions"]["'"$sess_name"'"]["windows"] for p in w["panes"])')"
assert_eq "True" "$all_cwds_match" "Yazi, agy, Lazygit, Neovim, and shell all start in exact space-containing repo path"

# 3. Reopening the same project reconnects without spawning duplicate agents (Checklist #3)
pane_total_before="$(tmux_state_query 'sum(len(w["panes"]) for w in st["sessions"]["'"$sess_name"'"]["windows"])')"
reopen_out="$(ATW_FORCE_ATTACH=1 bash "$ATW_BIN_UNDER_TEST" "$SPACE_REPO")"
pane_total_after="$(tmux_state_query 'sum(len(w["panes"]) for w in st["sessions"]["'"$sess_name"'"]["windows"])')"
assert_contains "$reopen_out" "Reconnecting to existing workspace" "shorthand atw [path] reconnects to existing session"
assert_eq "$pane_total_before" "$pane_total_after" "reopening does not spawn duplicate agent panes"

# 4. Neovim remote socket opener (`atw editor-open`) + fallback when socket is absent (Checklist #6)
python3 - "${ATW_RUNTIME_DIR}/${sess_name}.nvim.sock" <<'PYEOF'
import os, socket, sys
sock_path = sys.argv[1]
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sock_path)
PYEOF

ATW_SESSION="$sess_name" bash "$ATW_BIN_UNDER_TEST" editor-open "${SPACE_REPO}/README.md"
nvim_log_content="$(cat "$MOCK_NVIM_LOG")"
assert_contains "$nvim_log_content" "--server ${ATW_RUNTIME_DIR}/${sess_name}.nvim.sock --remote" "editor-open uses Neovim --server --remote when socket exists"
active_win_after_open="$(tmux_state_query '[w["name"] for w in st["sessions"]["'"$sess_name"'"]["windows"] if w["id"] == st["sessions"]["'"$sess_name"'"]["active_window"]][0]')"
assert_eq "editor" "$active_win_after_open" "editor-open focuses the editor window"
rm -f "${ATW_RUNTIME_DIR}/${sess_name}.nvim.sock"

# Fallback when socket does not exist opens standalone editor without failing
: > "$MOCK_NVIM_LOG"
ATW_SESSION="$sess_name" bash "$ATW_BIN_UNDER_TEST" editor-open "${SPACE_REPO}/notes.txt"
nvim_fallback_log="$(cat "$MOCK_NVIM_LOG")"
assert_not_contains "$nvim_fallback_log" "--server" "editor-open falls back cleanly to new editor instance when socket is absent"
assert_contains "$nvim_fallback_log" "notes.txt" "fallback editor opens target file"

# 5. Blocking --dangerously-skip-permissions in config extra_args (Checklist #8)
mkdir -p "$ATW_CONFIG_DIR"
cat > "$ATW_CONFIG_FILE" <<EOF
[agent]
extra_args = "--dangerously-skip-permissions"
EOF
SAFE_REPO="${TEST_SANDBOX}/safe-repo"
mkdir -p "$SAFE_REPO"
warn_out="$(ATW_FORCE_ATTACH=1 bash "$ATW_BIN_UNDER_TEST" open "$SAFE_REPO" 2>&1)"
safe_sess="$(tmux_state_query '[k for k in st["sessions"] if "safe-repo" in k][0]')"
agent_cmd_str="$(tmux_state_query '[p["cmd"] for p in st["sessions"]["'"$safe_sess"'"]["windows"][0]["panes"] if p["options"].get("@atw_role") == "agent"][0]')"
assert_contains "$warn_out" "Ignoring '--dangerously-skip-permissions'" "warns when config attempts to skip permissions"
assert_not_contains "$agent_cmd_str" "dangerously-skip-permissions" "never passes --dangerously-skip-permissions to agy"
rm -f "$ATW_CONFIG_FILE"

# 6. Compact terminal dimensions adapt layout cleanly without tiny panes
TINY_REPO="${TEST_SANDBOX}/compact-repo"
mkdir -p "$TINY_REPO"
ATW_TERM_COLS=80 ATW_TERM_LINES=20 bash "$ATW_BIN_UNDER_TEST" open "$TINY_REPO" --detach >/dev/null
tiny_sess="$(tmux_state_query '[k for k in st["sessions"] if "compact-repo" in k][0]')"
tiny_ws_panes="$(tmux_state_query 'len(st["sessions"]["'"$tiny_sess"'"]["windows"][0]["panes"])')"
assert_eq "1" "$tiny_ws_panes" "80x20 compact terminal avoids cramped splits in workspace window"

# 7. Verify uncommitted Git changes were 100% preserved across open/diff/status/stop (Checklist #14)
bash "$ATW_BIN_UNDER_TEST" diff "$SPACE_REPO" --detach >/dev/null
status_str="$(bash "$ATW_BIN_UNDER_TEST" status-render right "$sess_name")"
assert_contains "$status_str" "(~3)" "status bar accurately counts 3 uncommitted changes"
bash "$ATW_BIN_UNDER_TEST" stop "$sess_name" --yes >/dev/null
git_after="$(git -C "$SPACE_REPO" status --porcelain=v1)"
assert_eq "$git_before" "$git_after" "uncommitted staged, unstaged, and untracked Git changes remain completely untouched"

teardown_test_sandbox
exit "$TEST_FAIL_COUNT"
