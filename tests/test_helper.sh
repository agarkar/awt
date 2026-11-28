#!/usr/bin/env bash
# Shared test assertions and stateful mock environment for ATW automated tests.

set -euo pipefail

TESTS_DIR="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ATW_REPO_ROOT="$(cd -P "${TESTS_DIR}/.." && pwd)"
ATW_BIN_UNDER_TEST="${ATW_REPO_ROOT}/bin/atw"

TEST_PASS_COUNT=0
TEST_FAIL_COUNT=0

test_pass() {
  TEST_PASS_COUNT=$((TEST_PASS_COUNT + 1))
  printf '  [PASS] %s\n' "$1"
}

test_fail() {
  TEST_FAIL_COUNT=$((TEST_FAIL_COUNT + 1))
  printf '  [FAIL] %s\n' "$1" >&2
  if [ $# -gt 1 ]; then
    printf '         %s\n' "$2" >&2
  fi
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [ "$expected" = "$actual" ]; then
    test_pass "$msg"
  else
    test_fail "$msg" "expected='${expected}', actual='${actual}'"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  case "$haystack" in
    *"$needle"*) test_pass "$msg" ;;
    *) test_fail "$msg" "missing substring '${needle}' in output: ${haystack}" ;;
  esac
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local msg="$3"
  case "$haystack" in
    *"$needle"*) test_fail "$msg" "unexpected substring '${needle}' found in output" ;;
    *) test_pass "$msg" ;;
  esac
}

assert_file_exists() {
  local path="$1"
  local msg="$2"
  if [ -e "$path" ] || [ -L "$path" ]; then
    test_pass "$msg"
  else
    test_fail "$msg" "expected path to exist: ${path}"
  fi
}

assert_file_missing() {
  local path="$1"
  local msg="$2"
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    test_pass "$msg"
  else
    test_fail "$msg" "expected path to be absent: ${path}"
  fi
}

file_checksum() {
  local path="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$path" | awk '{print $1}'
  else
    shasum -a 256 "$path" | awk '{print $1}'
  fi
}

# Create an isolated temporary sandbox under /tmp with mock tools & clean $HOME
setup_test_sandbox() {
  TEST_SANDBOX="$(mktemp -d /tmp/atw-test.XXXXXX)"
  export HOME="${TEST_SANDBOX}/home"
  export XDG_CONFIG_HOME="${HOME}/.config"
  export XDG_DATA_HOME="${HOME}/.local/share"
  export ATW_CONFIG_DIR="${XDG_CONFIG_HOME}/atw"
  export ATW_CONFIG_FILE="${ATW_CONFIG_DIR}/config.toml"
  export ATW_RUNTIME_DIR="${TEST_SANDBOX}/runtime"
  export MOCK_BIN_DIR="${TEST_SANDBOX}/mock-bin"
  export MOCK_TMUX_STATE="${TEST_SANDBOX}/tmux-state.json"
  export MOCK_NVIM_LOG="${TEST_SANDBOX}/nvim.log"
  export NO_COLOR=1
  unset TMUX || true

  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$ATW_RUNTIME_DIR" "$MOCK_BIN_DIR"
  chmod 700 "$ATW_RUNTIME_DIR"

  create_mock_binaries "$MOCK_BIN_DIR"
  export PATH="${MOCK_BIN_DIR}:${PATH}"
}

teardown_test_sandbox() {
  if [ -n "${TEST_SANDBOX:-}" ] && [ -d "$TEST_SANDBOX" ]; then
    rm -rf "$TEST_SANDBOX"
  fi
}

# Install stateful mock tmux + mock yazi/lazygit/nvim/fzf/rg/agy binaries into $1
create_mock_binaries() {
  local dir="$1"

  # 1. Stateful mock `tmux` backed by $MOCK_TMUX_STATE JSON
  cat > "${dir}/tmux" <<'PYEOF'
#!/usr/bin/env python3
import json
import os
import re
import shlex
import sys

STATE_PATH = os.environ.get("MOCK_TMUX_STATE", "/tmp/mock-tmux-state.json")

def load_state():
    if os.path.exists(STATE_PATH):
        with open(STATE_PATH, "r", encoding="utf-8") as f:
            return json.load(f)
    return {
        "next_win": 1,
        "next_pane": 1,
        "global_options": {},
        "sessions": {},
        "bindings": {},
        "sourced_files": [],
        "events": [],
    }

def save_state(st):
    with open(STATE_PATH, "w", encoding="utf-8") as f:
        json.dump(st, f, indent=2)

def clean_sess_target(raw):
    if not raw:
        return ""
    s = raw[1:] if raw.startswith("=") else raw
    return s.split(":", 1)[0]

def infer_proc(cmd_str):
    for name in ("agy", "yazi", "lazygit", "nvim", "vim"):
        if name in cmd_str:
            return name
    return "bash"

def expand_fmt(fmt, ctx):
    def repl(m):
        key = m.group(1)
        return str(ctx.get(key, ""))
    out = re.sub(r"#\{([^}]+)\}", repl, fmt)
    out = out.replace("#S", str(ctx.get("session_name", "")))
    out = out.replace("#W", str(ctx.get("window_name", "")))
    return out

def find_pane(st, pane_id):
    for sname, sess in st["sessions"].items():
        for win in sess["windows"]:
            for pane in win["panes"]:
                if pane["id"] == pane_id:
                    return sname, sess, win, pane
    return None, None, None, None

def find_window(st, win_id):
    for sname, sess in st["sessions"].items():
        for win in sess["windows"]:
            if win["id"] == win_id:
                return sname, sess, win
    return None, None, None

def current_session_name(st):
    tmux_env = os.environ.get("TMUX", "")
    if ":" in tmux_env:
        cand = tmux_env.split(":")[-1]
        if cand in st["sessions"]:
            return cand
    if st["sessions"]:
        return next(iter(st["sessions"].keys()))
    return ""

def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(0)
    if args[0] in ("--version", "-V"):
        print("tmux 3.4-mock")
        sys.exit(0)

    st = load_state()
    sub = args[0]
    rest = args[1:]

    if sub == "has-session":
        target = ""
        i = 0
        while i < len(rest):
            if rest[i] == "-t" and i + 1 < len(rest):
                target = clean_sess_target(rest[i + 1])
                i += 2
            else:
                i += 1
        sys.exit(0 if target in st["sessions"] else 1)

    if sub == "new-session":
        sname = "0"
        wname = "bash"
        cwd = os.getcwd()
        print_flag = False
        fmt = "#{session_name}"
        cmd_parts = []
        i = 0
        while i < len(rest):
            a = rest[i]
            if a == "-d":
                i += 1
            elif a == "-P":
                print_flag = True
                i += 1
            elif a == "-F":
                fmt = rest[i + 1]; i += 2
            elif a == "-s":
                sname = rest[i + 1]; i += 2
            elif a == "-n":
                wname = rest[i + 1]; i += 2
            elif a in ("-x", "-y"):
                i += 2
            elif a == "-c":
                cwd = rest[i + 1]; i += 2
            else:
                cmd_parts = rest[i:]
                break
        cmd_str = " ".join(cmd_parts)
        wid = f"@{st['next_win']}"; st["next_win"] += 1
        pid = f"%{st['next_pane']}"; st["next_pane"] += 1
        pane = {"id": pid, "cwd": cwd, "cmd": cmd_str, "proc": infer_proc(cmd_str), "options": {}}
        win = {"id": wid, "index": 0, "name": wname, "panes": [pane], "active_pane": pid}
        st["sessions"][sname] = {
            "name": sname,
            "attached": 0,
            "options": {},
            "env": {},
            "windows": [win],
            "active_window": wid,
        }
        st["events"].append(f"new-session:{sname}")
        save_state(st)
        if print_flag:
            print(expand_fmt(fmt, {"session_name": sname, "window_id": wid, "pane_id": pid, "window_name": wname}))
        sys.exit(0)

    if sub == "split-window":
        direction = "v"
        print_flag = False
        fmt = "#{pane_id}"
        target = ""
        pct = "50"
        cwd = os.getcwd()
        cmd_parts = []
        i = 0
        while i < len(rest):
            a = rest[i]
            if a == "-h":
                direction = "h"; i += 1
            elif a == "-v":
                direction = "v"; i += 1
            elif a == "-P":
                print_flag = True; i += 1
            elif a == "-F":
                fmt = rest[i + 1]; i += 2
            elif a == "-t":
                target = rest[i + 1]; i += 2
            elif a == "-p":
                pct = rest[i + 1]; i += 2
            elif a == "-c":
                cwd = rest[i + 1]; i += 2
            else:
                cmd_parts = rest[i:]
                break
        sname, sess, win, _ = find_pane(st, target)
        if not win:
            sys.exit(1)
        pid = f"%{st['next_pane']}"; st["next_pane"] += 1
        cmd_str = " ".join(cmd_parts)
        pane = {
            "id": pid,
            "cwd": cwd,
            "cmd": cmd_str,
            "proc": infer_proc(cmd_str),
            "split": direction,
            "pct": pct,
            "options": {},
        }
        win["panes"].append(pane)
        win["active_pane"] = pid
        save_state(st)
        if print_flag:
            print(expand_fmt(fmt, {"session_name": sname, "window_id": win["id"], "pane_id": pid, "window_name": win["name"]}))
        sys.exit(0)

    if sub == "new-window":
        detached = False
        print_flag = False
        fmt = "#{pane_id}"
        target = ""
        wname = "bash"
        cwd = os.getcwd()
        cmd_parts = []
        i = 0
        while i < len(rest):
            a = rest[i]
            if a == "-d":
                detached = True; i += 1
            elif a == "-P":
                print_flag = True; i += 1
            elif a == "-F":
                fmt = rest[i + 1]; i += 2
            elif a == "-t":
                target = clean_sess_target(rest[i + 1]); i += 2
            elif a == "-n":
                wname = rest[i + 1]; i += 2
            elif a == "-c":
                cwd = rest[i + 1]; i += 2
            else:
                cmd_parts = rest[i:]
                break
        sess = st["sessions"].get(target)
        if not sess:
            sys.exit(1)
        wid = f"@{st['next_win']}"; st["next_win"] += 1
        pid = f"%{st['next_pane']}"; st["next_pane"] += 1
        cmd_str = " ".join(cmd_parts)
        idx = len(sess["windows"])
        pane = {"id": pid, "cwd": cwd, "cmd": cmd_str, "proc": infer_proc(cmd_str), "options": {}}
        win = {"id": wid, "index": idx, "name": wname, "panes": [pane], "active_pane": pid}
        sess["windows"].append(win)
        if not detached:
            sess["active_window"] = wid
        save_state(st)
        if print_flag:
            print(expand_fmt(fmt, {"session_name": target, "window_id": wid, "pane_id": pid, "window_name": wname}))
        sys.exit(0)

    if sub == "set-option":
        pane_scope = False
        global_scope = False
        target = ""
        pos = []
        i = 0
        while i < len(rest):
            a = rest[i]
            if a in ("-p",):
                pane_scope = True; i += 1
            elif a in ("-g", "-gq", "-qg"):
                global_scope = True; i += 1
            elif a == "-q":
                i += 1
            elif a == "-t":
                target = rest[i + 1]; i += 2
            else:
                pos.append(a); i += 1
        if len(pos) >= 2:
            key, val = pos[0], pos[1]
            if pane_scope:
                _, _, _, pane = find_pane(st, target)
                if pane is not None:
                    pane["options"][key] = val
            elif global_scope:
                st["global_options"][key] = val
            else:
                sess = st["sessions"].get(clean_sess_target(target))
                if sess is not None:
                    sess["options"][key] = val
            save_state(st)
        sys.exit(0)

    if sub == "show-options":
        global_scope = False
        quiet = False
        target = ""
        pos = []
        i = 0
        while i < len(rest):
            a = rest[i]
            if a.startswith("-") and a != "-t":
                if "g" in a:
                    global_scope = True
                if "q" in a:
                    quiet = True
                i += 1
            elif a == "-t":
                target = rest[i + 1]; i += 2
            else:
                pos.append(a); i += 1
        key = pos[0] if pos else ""
        val = None
        if global_scope:
            val = st["global_options"].get(key)
        else:
            sess = st["sessions"].get(clean_sess_target(target))
            if sess:
                val = sess["options"].get(key)
        if val is not None:
            print(val)
            sys.exit(0)
        sys.exit(0 if quiet else 1)

    if sub == "set-environment":
        target = ""
        pos = []
        i = 0
        while i < len(rest):
            if rest[i] == "-t":
                target = clean_sess_target(rest[i + 1]); i += 2
            else:
                pos.append(rest[i]); i += 1
        sess = st["sessions"].get(target)
        if sess and len(pos) >= 2:
            sess["env"][pos[0]] = pos[1]
            save_state(st)
        sys.exit(0)

    if sub == "source-file":
        fpath = rest[0]
        st["sourced_files"].append(fpath)
        if os.path.isfile(fpath):
            with open(fpath, "r", encoding="utf-8") as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("set-option"):
                        toks = shlex.split(line)
                        if len(toks) >= 4 and toks[1] in ("-g", "-gq"):
                            st["global_options"][toks[2]] = toks[3]
        save_state(st)
        sys.exit(0)

    if sub == "bind-key":
        table = "prefix"
        i = 0
        if len(rest) >= 2 and rest[0] == "-T":
            table = rest[1]
            rest = rest[2:]
        if rest:
            key = rest[0]
            st["bindings"][f"{table}:{key}"] = " ".join(rest[1:])
            save_state(st)
        sys.exit(0)

    if sub == "list-sessions":
        if not st["sessions"]:
            sys.exit(1)
        fmt = "#{session_name}"
        if "-F" in rest:
            fmt = rest[rest.index("-F") + 1]
        for sname, sess in st["sessions"].items():
            ctx = {
                "session_name": sname,
                "session_attached": sess["attached"],
                "session_windows": len(sess["windows"]),
            }
            ctx.update(sess["options"])
            print(expand_fmt(fmt, ctx))
        sys.exit(0)

    if sub == "list-panes":
        target = ""
        fmt = "#{pane_id}"
        i = 0
        while i < len(rest):
            if rest[i] == "-s":
                i += 1
            elif rest[i] == "-t":
                target = clean_sess_target(rest[i + 1]); i += 2
            elif rest[i] == "-F":
                fmt = rest[i + 1]; i += 2
            else:
                i += 1
        sess = st["sessions"].get(target)
        if not sess:
            sys.exit(1)
        for win in sess["windows"]:
            for pane in win["panes"]:
                ctx = {
                    "session_name": target,
                    "window_index": win["index"],
                    "window_name": win["name"],
                    "window_id": win["id"],
                    "pane_id": pane["id"],
                    "pane_current_command": pane["proc"],
                    "pane_current_path": pane["cwd"],
                }
                ctx.update(pane["options"])
                print(expand_fmt(fmt, ctx))
        sys.exit(0)

    if sub == "select-window":
        wid = rest[rest.index("-t") + 1] if "-t" in rest else ""
        sname, sess, win = find_window(st, wid)
        if sess and win:
            sess["active_window"] = wid
            st["events"].append(f"select-window:{sname}:{win['name']}")
            save_state(st)
        sys.exit(0)

    if sub == "select-pane":
        pid = rest[rest.index("-t") + 1] if "-t" in rest else ""
        sname, sess, win, pane = find_pane(st, pid)
        if sess and win and pane:
            sess["active_window"] = win["id"]
            win["active_pane"] = pid
            st["events"].append(f"select-pane:{sname}:{pid}:{pane['options'].get('@atw_role','')}")
            save_state(st)
        sys.exit(0)

    if sub == "kill-pane":
        pid = rest[rest.index("-t") + 1] if "-t" in rest else ""
        sname, sess, win, pane = find_pane(st, pid)
        if win and pane:
            win["panes"] = [p for p in win["panes"] if p["id"] != pid]
            if not win["panes"] and sess:
                sess["windows"] = [w for w in sess["windows"] if w["id"] != win["id"]]
            save_state(st)
        sys.exit(0)

    if sub == "display-message":
        target = ""
        fmt = ""
        i = 0
        while i < len(rest):
            if rest[i] == "-p":
                i += 1
            elif rest[i] == "-t":
                target = clean_sess_target(rest[i + 1]); i += 2
            else:
                fmt = rest[i]; i += 1
        sname = target or current_session_name(st)
        sess = st["sessions"].get(sname)
        if not sess:
            sys.exit(1)
        active_wname = ""
        for w in sess["windows"]:
            if w["id"] == sess.get("active_window"):
                active_wname = w["name"]
                break
        print(expand_fmt(fmt, {"session_name": sname, "window_name": active_wname}))
        sys.exit(0)

    if sub == "attach-session":
        target = clean_sess_target(rest[rest.index("-t") + 1]) if "-t" in rest else ""
        if target not in st["sessions"]:
            sys.exit(1)
        st["sessions"][target]["attached"] = 1
        st["events"].append(f"attach-session:{target}")
        save_state(st)
        sys.exit(0)

    if sub == "switch-client":
        target = clean_sess_target(rest[rest.index("-t") + 1]) if "-t" in rest else ""
        if target not in st["sessions"]:
            sys.exit(1)
        st["sessions"][target]["attached"] = 1
        st["events"].append(f"switch-client:{target}")
        save_state(st)
        sys.exit(0)

    if sub == "kill-session":
        target = clean_sess_target(rest[rest.index("-t") + 1]) if "-t" in rest else ""
        if target not in st["sessions"]:
            sys.exit(1)
        del st["sessions"][target]
        st["events"].append(f"kill-session:{target}")
        save_state(st)
        sys.exit(0)

    if sub == "send-keys":
        st["events"].append("send-keys:" + " ".join(rest))
        save_state(st)
        sys.exit(0)

    sys.exit(0)

if __name__ == "__main__":
    main()
PYEOF
  chmod +x "${dir}/tmux"

  # 2. Mock `yazi`, `lazygit`, `fzf`, `rg`
  for tool in yazi lazygit fzf rg; do
    cat > "${dir}/${tool}" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ] || [ "\${1:-}" = "-V" ]; then
  echo "${tool} 1.0.0-mock"
  exit 0
fi
exit 0
EOF
    chmod +x "${dir}/${tool}"
  done

  # 3. Mock `nvim` supporting `--help` (`--listen` / `--server`), `--remote-expr`, and logging `--remote` calls
  cat > "${dir}/nvim" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then
  echo "NVIM v0.10.2-mock"
  exit 0
fi
if [ "${1:-}" = "--help" ]; then
  echo "Usage: nvim [options] [file]"
  echo "  --listen <address>   Serve RPC API from this address"
  echo "  --server <address>   Connect to this Nvim server"
  echo "  --remote <files>     Edit files on the target server"
  exit 0
fi
case " $* " in
  *" --remote-expr "*)
    echo "1"
    exit 0
    ;;
esac
printf 'nvim %s\n' "$*" >> "${MOCK_NVIM_LOG:-/tmp/nvim.log}"
exit 0
EOF
  chmod +x "${dir}/nvim"

  # 4. Symlink real `agy` if installed on host, else provide faithful mock `agy`
  if command -v /home/gbuilder/.local/bin/agy >/dev/null 2>&1; then
    ln -sf /home/gbuilder/.local/bin/agy "${dir}/agy"
  elif command -v agy >/dev/null 2>&1; then
    ln -sf "$(command -v agy)" "${dir}/agy"
  else
    cat > "${dir}/agy" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "1.5.19-mock"; exit 0 ;;
  --help)
    echo "Usage of agy:"
    echo "  --agent"
    echo "  --continue"
    echo "  --resume"
    echo "  --model"
    echo "  conversations"
    exit 0
    ;;
  conversations)
    echo "conv-1234abcd  2m ago  12 KB"
    exit 0
    ;;
esac
exit 0
EOF
    chmod +x "${dir}/agy"
  fi
}

# Helper to query mock tmux JSON state via python3
tmux_state_query() {
  local expr="$1"
  python3 - "$MOCK_TMUX_STATE" "$expr" <<'PYEOF'
import json, sys
path, expr = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as f:
    st = json.load(f)
val = eval(expr, {"st": st, "len": len})
if isinstance(val, (dict, list)):
    print(json.dumps(val))
else:
    print(val)
PYEOF
}
