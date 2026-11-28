#!/usr/bin/env bash
# Automated tests for multi-project sessions, attach/switch, stop isolation, navigation, agent/resume, and approvals.

set -euo pipefail
# shellcheck source=test_helper.sh
source "$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

printf '=== Running test-sessions.sh ===\n'

setup_test_sandbox

# 1. Separate sessions even when two projects share the exact same basename (Checklist #4)
PROJ_A="${TEST_SANDBOX}/org-alpha/service"
PROJ_B="${TEST_SANDBOX}/org-beta/service"
mkdir -p "$PROJ_A" "$PROJ_B"

bash "$ATW_BIN_UNDER_TEST" open "$PROJ_A" --detach >/dev/null
bash "$ATW_BIN_UNDER_TEST" open "$PROJ_B" --detach >/dev/null

# Also create an unrelated non-ATW user tmux session (Checklist #10)
tmux new-session -d -s "personal-notes" -c "$HOME" "bash" >/dev/null

total_tmux_sessions="$(tmux_state_query 'len(st["sessions"])')"
assert_eq "3" "$total_tmux_sessions" "two ATW projects with identical basename + 1 user session coexist without collision"

list_out="$(bash "$ATW_BIN_UNDER_TEST" list)"
assert_contains "$list_out" "$PROJ_A" "atw list displays first project"
assert_contains "$list_out" "$PROJ_B" "atw list displays second project"
assert_not_contains "$list_out" "personal-notes" "atw list excludes unrelated user tmux sessions"

sess_a="$(tmux_state_query '[k for k,v in st["sessions"].items() if v["options"].get("@atw_project_root") == "'"$(cd "$PROJ_A" && pwd -P)"'"][0]')"
sess_b="$(tmux_state_query '[k for k,v in st["sessions"].items() if v["options"].get("@atw_project_root") == "'"$(cd "$PROJ_B" && pwd -P)"'"][0]')"

# 2. Attach outside tmux vs switch-client inside tmux (Checklist #9)
ATW_FORCE_ATTACH=1 bash "$ATW_BIN_UNDER_TEST" attach "$PROJ_A" >/dev/null
last_ev="$(tmux_state_query 'st["events"][-1]')"
assert_eq "attach-session:${sess_a}" "$last_ev" "outside tmux, atw attach invokes attach-session"

TMUX="/tmp/tmux-mock/default,123,0:${sess_a}" bash "$ATW_BIN_UNDER_TEST" attach "$PROJ_B" >/dev/null
last_ev_inside="$(tmux_state_query 'st["events"][-1]')"
assert_eq "switch-client:${sess_b}" "$last_ev_inside" "inside tmux, atw attach invokes switch-client"

# 3. Role focus shortcuts (`atw focus-pane` used by Prefix + a/f/g/e/s) (Checklist #7)
for role in files git editor shell agent; do
  bash "$ATW_BIN_UNDER_TEST" focus-pane "$role" "$sess_a"
  ev="$(tmux_state_query 'st["events"][-1]')"
  assert_contains "$ev" ":${role}" "focus-pane selects role '${role}'"
done

# 4. Secondary agent windows (`Prefix + n` / `atw new-agent-window`), `atw agents`, `atw resume`, `atw approvals`
bash "$ATW_BIN_UNDER_TEST" new-agent-window "$sess_a"
agents_out="$(bash "$ATW_BIN_UNDER_TEST" agents "$sess_a" --no-conversations)"
assert_contains "$agents_out" "primary" "atw agents identifies primary agent pane"
assert_contains "$agents_out" "secondary" "atw agents identifies secondary agent window"

bash "$ATW_BIN_UNDER_TEST" resume "conv-abc12345" --path "$PROJ_A" --detach >/dev/null
resume_cmd="$(tmux_state_query '[w["panes"][0]["cmd"] for w in st["sessions"]["'"$sess_a"'"]["windows"] if w["name"].startswith("resume-")][0]')"
assert_contains "$resume_cmd" "'--resume' 'conv-abc12345'" "atw resume <id> invokes verified native agy --resume <id> in new window"

bash "$ATW_BIN_UNDER_TEST" resume --path "$PROJ_B" --detach >/dev/null
cont_cmd="$(tmux_state_query '[w["panes"][0]["cmd"] for w in st["sessions"]["'"$sess_b"'"]["windows"] if w["name"] == "agent-resume"][0]')"
assert_contains "$cont_cmd" "'--continue'" "atw resume (no id) invokes verified native agy --continue"

# 5. Approvals focus agent pane without ever sending synthetic keystrokes (Checklist #8)
approvals_out="$(bash "$ATW_BIN_UNDER_TEST" approvals "$sess_a" --detach 2>&1)"
assert_contains "$approvals_out" "Focusing Antigravity agent pane" "atw approvals focuses live agent pane"
send_keys_count="$(tmux_state_query 'len([e for e in st["events"] if e.startswith("send-keys:")])')"
assert_eq "0" "$send_keys_count" "zero simulated keystrokes (send-keys) emitted across all commands"

# 6. Interrupted/closed primary agent pane recovery via `atw agent` (Checklist #13)
primary_pid="$(tmux_state_query '[p["id"] for w in st["sessions"]["'"$sess_b"'"]["windows"] for p in w["panes"] if p["options"].get("@atw_role") == "agent"][0]')"
for pid in $(tmux_state_query '" ".join(p["id"] for w in st["sessions"]["'"$sess_b"'"]["windows"] for p in w["panes"] if p["options"].get("@atw_role") == "agent")'); do
  tmux kill-pane -t "$pid"
done
bash "$ATW_BIN_UNDER_TEST" agent "$PROJ_B" --detach >/dev/null
recovered_cnt="$(tmux_state_query 'len([p for w in st["sessions"]["'"$sess_b"'"]["windows"] for p in w["panes"] if p["options"].get("@atw_role") == "agent"])')"
assert_eq "1" "$recovered_cnt" "atw agent cleanly recreates agent pane if all agent panes were closed"

# 7. `atw stop` confirmation requirement + stopping one workspace preserves others (Checklist #10)
set +e
no_confirm_out="$(bash "$ATW_BIN_UNDER_TEST" stop "$sess_a" </dev/null 2>&1)"
no_confirm_rc=$?
non_atw_stop_out="$(bash "$ATW_BIN_UNDER_TEST" stop "personal-notes" --yes 2>&1)"
non_atw_stop_rc=$?
set -e
assert_eq "1" "$no_confirm_rc" "atw stop refuses to kill session without confirmation in non-interactive mode"
assert_eq "1" "$non_atw_stop_rc" "atw stop refuses to stop non-ATW user session"

bash "$ATW_BIN_UNDER_TEST" stop "$sess_a" --yes >/dev/null
remaining_sessions="$(tmux_state_query 'sorted(list(st["sessions"].keys()))')"
assert_not_contains "$remaining_sessions" "$sess_a" "stopped session is removed"
assert_contains "$remaining_sessions" "$sess_b" "other ATW project session is unaffected"
assert_contains "$remaining_sessions" "personal-notes" "unrelated user tmux session is unaffected"

teardown_test_sandbox
exit "$TEST_FAIL_COUNT"
