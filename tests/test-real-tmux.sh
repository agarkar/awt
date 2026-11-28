#!/usr/bin/env bash
# End-to-end integration test against REAL `tmux` using a real PTY client and actual Prefix keystrokes.
# Exercises Prefix+g (Lazygit) -> Prefix+a (back to Antigravity), zoomed panes, editor/shell windows,
# `atw reload` on pre-existing sessions, and `atw doctor` tmux version detection.

set -euo pipefail
# shellcheck source=test_helper.sh
source "$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

printf '=== Running test-real-tmux.sh ===\n'

REAL_TMUX=""
for cand in /usr/bin/tmux /usr/local/bin/tmux /opt/homebrew/bin/tmux; do
  if [ -x "$cand" ]; then
    REAL_TMUX="$cand"
    break
  fi
done

if [ -z "$REAL_TMUX" ]; then
  printf '  [SKIP] Real tmux binary not found on host; skipping real-tmux PTY test.\n'
  exit 0
fi

RT_SANDBOX="$(mktemp -d /tmp/atw-real-tmux.XXXXXX)"
cleanup_rt() {
  TMUX_TMPDIR="${RT_SANDBOX}/tmux" "$REAL_TMUX" kill-server >/dev/null 2>&1 || true
  rm -rf "$RT_SANDBOX"
}
trap cleanup_rt EXIT

export TMUX_TMPDIR="${RT_SANDBOX}/tmux"
export HOME="${RT_SANDBOX}/home"
export XDG_CONFIG_HOME="${HOME}/.config"
export ATW_CONFIG_DIR="${XDG_CONFIG_HOME}/atw"
export ATW_CONFIG_FILE="${ATW_CONFIG_DIR}/config.toml"
export ATW_RUNTIME_DIR="${RT_SANDBOX}/runtime"
export ATW_BIN_TMUX="$REAL_TMUX"
export NO_COLOR=1
unset TMUX || true

mkdir -p "$TMUX_TMPDIR" "$HOME" "$XDG_CONFIG_HOME" "$ATW_RUNTIME_DIR" "${RT_SANDBOX}/bin" "${RT_SANDBOX}/repo"
chmod 700 "$TMUX_TMPDIR" "$ATW_RUNTIME_DIR"

# Create long-lived mock TUI binaries (`agy`, `yazi`, `lazygit`, `nvim`) so real tmux panes stay open
for tool in agy yazi lazygit nvim; do
  cat > "${RT_SANDBOX}/bin/${tool}" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then
  echo "${tool} 1.0.0-test"
  exit 0
fi
if [ "\${1:-}" = "--help" ]; then
  echo "Usage: ${tool} --continue --resume --agent --model conversations --listen --server"
  exit 0
fi
trap 'exit 0' TERM INT HUP
while :; do sleep 1; done
EOF
  chmod +x "${RT_SANDBOX}/bin/${tool}"
done
export PATH="${RT_SANDBOX}/bin:${PATH}"

# 1. Verify `atw doctor` detects real `tmux -V` version cleanly (not `usage: tmux ...`)
doc_out="$(bash "$ATW_BIN_UNDER_TEST" doctor)"
assert_not_contains "$doc_out" "usage: tmux" "doctor uses tmux -V instead of printing tmux usage error"
assert_contains "$doc_out" "tmux " "doctor reports real tmux version string"

# 2. Create real ATW workspace in detached mode
PROJ="${RT_SANDBOX}/repo"
git -C "$PROJ" init -q
ATW_TERM_COLS=140 ATW_TERM_LINES=40 bash "$ATW_BIN_UNDER_TEST" open "$PROJ" --detach >/dev/null

sess="$("$REAL_TMUX" list-sessions -F '#{session_name}' | head -n 1)"
managed_opt="$("$REAL_TMUX" show-options -t "$sess" -qv @atw_managed)"
assert_eq "1" "$managed_opt" "real tmux session has @atw_managed=1 set"

mouse_sess_opt="$("$REAL_TMUX" show-options -t "$sess" -qv mouse)"
mouse_glob_opt="$("$REAL_TMUX" show-options -gqv mouse)"
assert_eq "on" "$mouse_sess_opt" "real tmux ATW session enables session-scoped mouse=on"
assert_eq "off" "$mouse_glob_opt" "global tmux mouse option remains untouched (off)"

root_mouse_keys="$("$REAL_TMUX" list-keys -T root)"
assert_contains "$root_mouse_keys" "MouseDown1StatusLeft" "binds MouseDown1StatusLeft for ATW menu"
assert_contains "$root_mouse_keys" "MouseDown2StatusLeft" "binds MouseDown2StatusLeft for 1-click focus agent"
assert_contains "$root_mouse_keys" "MouseDown1StatusRight" "binds MouseDown1StatusRight for [⤢] expand icon and Git status"
assert_contains "$root_mouse_keys" "DoubleClick1Border" "binds DoubleClick1Border for pane zoom toggle"

prefix_stop_key="$("$REAL_TMUX" list-keys -T prefix Q)"
assert_contains "$prefix_stop_key" "confirm-before" "Prefix + Q binds interactive confirm-before stop prompt"

status_right_fmt="$("$REAL_TMUX" show-options -t "$sess" -qv status-right)"
assert_contains "$status_right_fmt" "[⤢]" "status-right renders clickable [⤢] expand icon"
assert_contains "$status_right_fmt" "[⤡]" "status-right renders clickable [⤡] restore icon when zoomed"

win_list="$("$REAL_TMUX" list-windows -t "$sess" -F '#{window_name}' | tr '\n' ',' | sed 's/,$//')"
assert_eq "workspace,editor,shell" "$win_list" "real tmux created workspace, editor, and shell windows"

# 3. Attach a real PTY client and send actual Ctrl+b + <key> sequences!
pty_results="$(python3 - "$REAL_TMUX" "$sess" <<'PYEOF'
import os
import pty
import select
import subprocess
import sys
import time

tmux_bin, sess = sys.argv[1], sys.argv[2]

def active_target():
    out = subprocess.check_output(
        [tmux_bin, "display-message", "-p", "-t", sess, "#{window_name}:#{@atw_role}:#{window_zoomed_flag}"],
        text=True,
    ).strip()
    return out

def wait_for_role(expected_prefix, timeout=3.0):
    deadline = time.time() + timeout
    last = ""
    while time.time() < deadline:
        last = active_target()
        if last.startswith(expected_prefix):
            return last
        time.sleep(0.05)
    return last

pid, master_fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.execvp(tmux_bin, [tmux_bin, "attach-session", "-t", f"={sess}"])

import fcntl, struct, termios
fcntl.ioctl(master_fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 140, 0, 0))

try:
    # Drain initial tmux screen draw
    end_init = time.time() + 0.4
    while time.time() < end_init:
        r, _, _ = select.select([master_fd], [], [], 0.05)
        if r:
            os.read(master_fd, 65536)

    results = {}
    results["initial"] = wait_for_role("workspace:agent:")

    # Press Prefix (Ctrl+b = \x02) + g -> focus Lazygit pane
    os.write(master_fd, b"\x02g")
    results["after_prefix_g"] = wait_for_role("workspace:git:")

    # Press Prefix + a from Lazygit -> must return to Antigravity agent pane!
    os.write(master_fd, b"\x02a")
    results["after_prefix_a_from_git"] = wait_for_role("workspace:agent:")

    # Focus Lazygit, zoom it full-screen (Prefix + z), then press Prefix + a -> must unzoom & focus agent!
    os.write(master_fd, b"\x02g")
    wait_for_role("workspace:git:")
    os.write(master_fd, b"\x02z")
    wait_for_role("workspace:git:1")
    os.write(master_fd, b"\x02a")
    results["after_prefix_a_from_zoomed_git"] = wait_for_role("workspace:agent:0")

    # Press Prefix + e -> switch to editor window, then Prefix + a -> back to workspace agent!
    os.write(master_fd, b"\x02e")
    results["after_prefix_e"] = wait_for_role("editor:editor:")
    os.write(master_fd, b"\x02a")
    results["after_prefix_a_from_editor"] = wait_for_role("workspace:agent:")

    # Press Prefix + s -> shell window, Prefix + f -> files pane
    os.write(master_fd, b"\x02s")
    results["after_prefix_s"] = wait_for_role("shell:shell:")
    os.write(master_fd, b"\x02f")
    results["after_prefix_f"] = wait_for_role("workspace:files:")

    # Click the `[⤢]` icon at bottom-right status bar (col 138, row 40) -> fullscreen zoom (1)!
    os.write(master_fd, b"\x1b[<0;138;40M\x1b[<0;138;40m")
    results["after_click_expand"] = wait_for_role("workspace:files:1")

    # Click `[⤡]` icon again at bottom-right status bar (col 138, row 40) -> restore split view (0)!
    os.write(master_fd, b"\x1b[<0;138;40M\x1b[<0;138;40m")
    results["after_click_restore"] = wait_for_role("workspace:files:0")

    # Press Prefix + Q (`\x02Q`) then `n` -> cancels stop prompt, session remains alive!
    os.write(master_fd, b"\x02Q")
    time.sleep(0.15)
    os.write(master_fd, b"n")
    time.sleep(0.15)
    results["alive_after_cancel_stop"] = "yes" if subprocess.call(
        [tmux_bin, "has-session", "-t", f"={sess}"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    ) == 0 else "no"

    # Detach cleanly with Prefix + d
    os.write(master_fd, b"\x02d")
    time.sleep(0.2)
    for k, v in results.items():
        print(f"{k}={v}")
finally:
    try:
        os.close(master_fd)
    except OSError:
        pass
    try:
        os.waitpid(pid, 0)
    except OSError:
        pass
PYEOF
)"

assert_contains "$pty_results" "initial=workspace:agent:0" "initial focus is primary Antigravity agent pane"
assert_contains "$pty_results" "after_prefix_g=workspace:git:0" "Prefix + g focuses Lazygit pane"
assert_contains "$pty_results" "after_prefix_a_from_git=workspace:agent:0" "Prefix + a from Lazygit focuses Antigravity agent pane"
assert_contains "$pty_results" "after_prefix_a_from_zoomed_git=workspace:agent:0" "Prefix + a from zoomed Lazygit unzooms and focuses Antigravity agent pane"
assert_contains "$pty_results" "after_prefix_e=editor:editor:0" "Prefix + e switches to Neovim editor window"
assert_contains "$pty_results" "after_prefix_a_from_editor=workspace:agent:0" "Prefix + a from editor window returns to Antigravity agent pane"
assert_contains "$pty_results" "after_prefix_s=shell:shell:0" "Prefix + s switches to shell window"
assert_contains "$pty_results" "after_prefix_f=workspace:files:0" "Prefix + f focuses Yazi files pane"
assert_contains "$pty_results" "after_click_expand=workspace:files:1" "clicking [⤢] icon expands active pane fullscreen"
assert_contains "$pty_results" "after_click_restore=workspace:files:0" "clicking [⤡] icon restores split layout back from fullscreen"
assert_contains "$pty_results" "alive_after_cancel_stop=yes" "Prefix + Q followed by 'n' cancels session stop safely"

# 4. Verify `atw reload` repairs a session whose @atw_managed option was missing
"$REAL_TMUX" set-option -t "$sess" -u @atw_managed
bash "$ATW_BIN_UNDER_TEST" reload "$sess" >/dev/null
assert_eq "1" "$("$REAL_TMUX" show-options -t "$sess" -qv @atw_managed)" "atw reload restores @atw_managed and bindings on running session"

# 5. Verify `Prefix + Q` followed by 'y' stops ONLY target ATW session while preserving sibling sessions!
"$REAL_TMUX" new-session -d -s "keep-me-alive"
python3 - "$REAL_TMUX" "$sess" <<'PYEOF'
import fcntl, os, pty, select, struct, sys, termios, time
tmux_bin, sess = sys.argv[1], sys.argv[2]
pid, mfd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.execvp(tmux_bin, [tmux_bin, "attach-session", "-t", f"={sess}"])
fcntl.ioctl(mfd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 140, 0, 0))
end = time.time() + 0.35
while time.time() < end:
    r, _, _ = select.select([mfd], [], [], 0.05)
    if r: os.read(mfd, 65536)
os.write(mfd, b"\x02Q")
time.sleep(0.15)
os.write(mfd, b"y\r")
time.sleep(0.4)
try:
    os.close(mfd)
except OSError:
    pass
PYEOF

if "$REAL_TMUX" has-session -t "=${sess}" 2>/dev/null; then
  test_fail "Prefix + Q followed by 'y' stops the ATW session"
else
  test_pass "Prefix + Q followed by 'y' stops the ATW session"
fi
if "$REAL_TMUX" has-session -t "=keep-me-alive" 2>/dev/null; then
  test_pass "Prefix + Q leaves other tmux sessions untouched"
else
  test_fail "Prefix + Q leaves other tmux sessions untouched"
fi

exit "$TEST_FAIL_COUNT"
