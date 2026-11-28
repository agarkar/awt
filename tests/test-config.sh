#!/usr/bin/env bash
# Automated tests for TOML configuration, keybinding conflict detection, status bar accuracy, and preserving dotfiles.

set -euo pipefail
# shellcheck source=test_helper.sh
source "$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

printf '=== Running test-config.sh ===\n'

setup_test_sandbox

# 1. Pre-populate user dotfiles to ensure ATW never modifies them (Checklist #11)
mkdir -p "${XDG_CONFIG_HOME}/yazi" "${XDG_CONFIG_HOME}/nvim" "${HOME}/.gemini/antigravity-cli"
cat > "${HOME}/.tmux.conf" <<'EOF'
set -g prefix C-a
bind f display-message "my custom f binding"
bind-key -T prefix g display-message "my custom g binding"
EOF
printf '%s\n' '# custom user yazi' > "${XDG_CONFIG_HOME}/yazi/yazi.toml"
printf '%s\n' '-- custom user init.lua' > "${XDG_CONFIG_HOME}/nvim/init.lua"
printf '%s\n' '{"theme":"dark"}' > "${HOME}/.gemini/antigravity-cli/settings.json"

sum_tmux_before="$(file_checksum "${HOME}/.tmux.conf")"
sum_yazi_before="$(file_checksum "${XDG_CONFIG_HOME}/yazi/yazi.toml")"
sum_nvim_before="$(file_checksum "${XDG_CONFIG_HOME}/nvim/init.lua")"
sum_agy_before="$(file_checksum "${HOME}/.gemini/antigravity-cli/settings.json")"

# 2. Write custom `~/.config/atw/config.toml` with custom proportions, clamped values, and custom keys
mkdir -p "$ATW_CONFIG_DIR"
cat > "$ATW_CONFIG_FILE" <<'EOF'
[workspace]
theme = "default"

[layout]
files_width_percent = 30
git_height_percent = 95   # should clamp to 50 max

[agent]
default_model = "gemini-pro"

[status]
enabled = true
interval_seconds = 10
show_git = true
show_workspace_id = true

[keybindings]
enabled = true
respect_existing = true
focus_agent = "A"
focus_editor = "E"

[mouse]
enabled = false
EOF

PROJ="${TEST_SANDBOX}/cfg-project"
mkdir -p "$PROJ"
git -C "$PROJ" init -q
git -C "$PROJ" checkout -q -b feat/status-bar
git -C "$PROJ" config user.email "dev@example.com"
git -C "$PROJ" config user.name "Developer"
printf 'hello\n' > "${PROJ}/app.sh"
git -C "$PROJ" add app.sh
git -C "$PROJ" commit -q -m "initial"

warn_out="$(bash "$ATW_BIN_UNDER_TEST" open "$PROJ" --detach 2>&1)"
sess="$(tmux_state_query 'list(st["sessions"].keys())[0]')"

# 3. Verify `~/.tmux.conf` key conflicts (`f` and `g`) were detected & skipped while `A` and `E` were bound
assert_contains "$warn_out" "Skipping Prefix + 'f' binding" "detects and skips conflicting 'f' binding in ~/.tmux.conf"
assert_contains "$warn_out" "Skipping Prefix + 'g' binding" "detects and skips conflicting 'g' binding in ~/.tmux.conf"

bound_f="$(tmux_state_query '"prefix:f" in st["bindings"]')"
bound_g="$(tmux_state_query '"prefix:g" in st["bindings"]')"
bound_A="$(tmux_state_query '"prefix:A" in st["bindings"]')"
bound_E="$(tmux_state_query '"prefix:E" in st["bindings"]')"
assert_eq "False" "$bound_f" "conflicting key 'f' was not overwritten in tmux"
assert_eq "False" "$bound_g" "conflicting key 'g' was not overwritten in tmux"
assert_eq "True" "$bound_A" "custom focus_agent = 'A' was bound"
assert_eq "True" "$bound_E" "custom focus_editor = 'E' was bound"
mouse_opt="$(tmux_state_query 'st["sessions"]["'"$sess"'"]["options"].get("mouse")')"
assert_eq "off" "$mouse_opt" "mouse.enabled = false sets session mouse option to off"

# 4. Verify pane proportions and clamping (files=30% -> right=70%, git clamped 95->50%)
right_pct="$(tmux_state_query 'st["sessions"]["'"$sess"'"]["windows"][0]["panes"][1]["pct"]')"
git_pct="$(tmux_state_query 'st["sessions"]["'"$sess"'"]["windows"][0]["panes"][2]["pct"]')"
assert_eq "70" "$right_pct" "files_width_percent=30 splits right pane at 70%"
assert_eq "50" "$git_pct" "git_height_percent=95 safely clamps to 50%"

# 5. Verify existing `~/.config/yazi` prevented ATW from overriding YAZI_CONFIG_HOME
files_cmd="$(tmux_state_query 'st["sessions"]["'"$sess"'"]["windows"][0]["panes"][0]["cmd"]')"
assert_not_contains "$files_cmd" "YAZI_CONFIG_HOME=" "preserves user's ~/.config/yazi when present"

# 6. Verify status bar accuracy (clean repo, no fabricated tokens/approvals)
status_right="$(bash "$ATW_BIN_UNDER_TEST" status-render right "$sess")"
assert_contains "$status_right" "git:feat/status-bar (clean)" "status bar shows verified Git branch and clean state"
assert_contains "$status_right" "win:workspace" "status bar shows active window"
assert_not_contains "$status_right" "tokens" "status bar never fabricates unverified token metrics"
assert_not_contains "$status_right" "approvals" "status bar never fabricates unverified approval counts"

# 7. Verify bundled Yazi TOML configs have no invalid top-level `"$schema"` keys (and parse cleanly in real Yazi if installed)
for yf in "${ATW_REPO_ROOT}/config/yazi/yazi.toml" "${ATW_REPO_ROOT}/config/yazi/keymap.toml"; do
  yf_content="$(cat "$yf")"
  assert_not_contains "$yf_content" '"$schema"' "$(basename "$yf") uses #:schema comment instead of invalid \$schema TOML key"
done

REAL_YAZI=""
for yc in "${HOME}/.cargo/bin/yazi" "/home/gbuilder/.cargo/bin/yazi" "/usr/local/bin/yazi" "/opt/homebrew/bin/yazi" "/usr/bin/yazi"; do
  if [ -x "$yc" ]; then
    REAL_YAZI="$yc"
    break
  fi
done
if [ -n "$REAL_YAZI" ]; then
  yazi_check="$(python3 - "$REAL_YAZI" "${ATW_REPO_ROOT}/config/yazi" <<'PYEOF'
import fcntl, os, pty, select, shutil, signal, struct, sys, tempfile, termios, time
yazi_bin, cfg_dir = sys.argv[1], sys.argv[2]
tmp_home = tempfile.mkdtemp(prefix="atw-yazi-parse-")
pid, fd = pty.fork()
if pid == 0:
    os.environ["YAZI_CONFIG_HOME"] = cfg_dir
    os.environ["XDG_STATE_HOME"] = tmp_home
    os.environ["XDG_CACHE_HOME"] = tmp_home
    os.environ["HOME"] = tmp_home
    os.environ["TERM"] = "xterm-256color"
    os.execvp(yazi_bin, [yazi_bin, cfg_dir])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
buf = b""
end = time.time() + 0.8
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(fd, 65536)
            if not chunk: break
            buf += chunk
            if b"\x1b[0c" in chunk or b"\x1b[c" in chunk:
                os.write(fd, b"\x1b[?62;c")
        except OSError:
            break
try:
    os.write(fd, b"q")
    time.sleep(0.1)
    os.close(fd)
except OSError:
    pass
try:
    os.kill(pid, signal.SIGKILL)
    os.waitpid(pid, 0)
except OSError:
    pass
shutil.rmtree(tmp_home, ignore_errors=True)
txt = buf.decode("utf-8", errors="replace")
if "Failed to parse" in txt or "TOML parse error" in txt:
    print("PARSE_ERROR")
else:
    print("OK")
PYEOF
)"
  assert_eq "OK" "$yazi_check" "real Yazi parses bundled config/yazi/{yazi,keymap}.toml cleanly without errors"

  # Also verify pressing Enter on a file in real Yazi 26.x passes the file path to `EDITOR="atw editor-open"`!
  yazi_open_check="$(python3 - "$REAL_YAZI" "${ATW_REPO_ROOT}/config/yazi" <<'PYEOF'
import fcntl, os, pty, select, shutil, signal, struct, sys, tempfile, termios, time
yazi_bin, cfg_dir = sys.argv[1], sys.argv[2]
d = tempfile.mkdtemp(prefix="atw-yazi-open-")
target = os.path.join(d, "hello world.txt")
open(target, "w").write("content\n")
rec = os.path.join(d, "rec.sh")
logf = os.path.join(d, "opened.log")
open(rec, "w").write(f"#!/usr/bin/env bash\nprintf '%s|%s\\n' \"$1\" \"$2\" > '{logf}'\n")
os.chmod(rec, 0o755)

pid, fd = pty.fork()
if pid == 0:
    os.environ["YAZI_CONFIG_HOME"] = cfg_dir
    os.environ["XDG_STATE_HOME"] = d
    os.environ["XDG_CACHE_HOME"] = d
    os.environ["HOME"] = d
    os.environ["EDITOR"] = f"{rec} editor-open"
    os.environ["TERM"] = "xterm-256color"
    os.execvp(yazi_bin, [yazi_bin, target])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
end = time.time() + 0.8
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(fd, 65536)
            if not chunk: break
            if b"\x1b[0c" in chunk or b"\x1b[c" in chunk:
                os.write(fd, b"\x1b[?62;c")
        except OSError:
            break
try:
    os.write(fd, b"\r")
    time.sleep(0.35)
    os.write(fd, b"q")
    time.sleep(0.1)
    os.close(fd)
except OSError:
    pass
try:
    os.kill(pid, signal.SIGKILL)
    os.waitpid(pid, 0)
except OSError:
    pass
out = open(logf).read().strip() if os.path.exists(logf) else "MISSING"
shutil.rmtree(d, ignore_errors=True)
print("OPEN_OK" if out == f"editor-open|{target}" else f"BAD:{out}")
PYEOF
)"
  assert_eq "OPEN_OK" "$yazi_open_check" "pressing Enter on a space-named file in real Yazi 26.x passes exact path to atw editor-open"
fi

# 8. Verify all pre-existing user dotfiles are byte-for-byte identical
assert_eq "$sum_tmux_before" "$(file_checksum "${HOME}/.tmux.conf")" "~/.tmux.conf unchanged"
assert_eq "$sum_yazi_before" "$(file_checksum "${XDG_CONFIG_HOME}/yazi/yazi.toml")" "~/.config/yazi/yazi.toml unchanged"
assert_eq "$sum_nvim_before" "$(file_checksum "${XDG_CONFIG_HOME}/nvim/init.lua")" "~/.config/nvim/init.lua unchanged"
assert_eq "$sum_agy_before"  "$(file_checksum "${HOME}/.gemini/antigravity-cli/settings.json")" "Antigravity settings.json unchanged"

teardown_test_sandbox
exit "$TEST_FAIL_COUNT"
