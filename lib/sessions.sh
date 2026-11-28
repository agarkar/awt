#!/usr/bin/env bash
# Session lifecycle management (`list`, `attach`, `stop`, target resolution) for ATW.

if [ -n "${ATW_SESSIONS_LOADED:-}" ]; then
  return 0
fi
ATW_SESSIONS_LOADED=1

# Wrapper around configured tmux binary
atw_tmux() {
  "$ATW_CFG_BIN_TMUX" "$@"
}

# Exact-match tmux session existence check
atw_session_exists() {
  local session="$1"
  [ -n "$session" ] || return 1
  atw_tmux has-session -t "=${session}" >/dev/null 2>&1
}

# Check if a tmux session is managed by ATW
atw_is_managed_session() {
  local session="$1"
  local flag=""
  flag="$(atw_tmux show-options -t "$session" -qv @atw_managed 2>/dev/null || true)"
  if [ "$flag" = "1" ]; then
    return 0
  fi
  case "$session" in
    atw-*) return 0 ;;
    *) return 1 ;;
  esac
}

# Return Neovim remote socket path for a session
atw_nvim_socket_for_session() {
  local session="$1"
  printf '%s/%s.nvim.sock\n' "$(atw_runtime_dir)" "$session"
}

# List active ATW sessions as pipe-separated lines (non-whitespace delimiter prevents empty-field collapse):
# session_name | workspace_id | attached_count | windows_count | project_root
atw_list_managed_sessions_raw() {
  if ! atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    return 0
  fi
  local raw=""
  raw="$(atw_tmux list-sessions -F '#{session_name}|#{@atw_managed}|#{@atw_workspace_id}|#{session_attached}|#{session_windows}|#{@atw_project_root}' 2>/dev/null || true)"
  [ -n "$raw" ] || return 0

  local sname managed wsid attached wins proot
  while IFS='|' read -r sname managed wsid attached wins proot; do
    [ -n "$sname" ] || continue
    if [ "$managed" = "1" ] || case "$sname" in atw-*) true ;; *) false ;; esac; then
      printf '%s|%s|%s|%s|%s\n' \
        "$sname" "${wsid:--}" "${attached:-0}" "${wins:-0}" "${proot:--}"
    fi
  done <<EOF
$raw
EOF
}

# Resolve a user argument (empty, session name, workspace ID, or directory path) to an active ATW session
atw_resolve_existing_session() {
  local query="${1:-}"

  # 1. Empty query: prefer current tmux session if inside an ATW session, else current directory's session
  if [ -z "$query" ]; then
    if [ -n "${TMUX:-}" ]; then
      local cur=""
      cur="$(atw_tmux display-message -p '#{session_name}' 2>/dev/null || true)"
      if [ -n "$cur" ] && atw_is_managed_session "$cur"; then
        printf '%s\n' "$cur"
        return 0
      fi
    fi
    local cwd_canon=""
    if cwd_canon="$(atw_canonical_dir ".")"; then
      local cwd_sess
      cwd_sess="$(atw_session_name_for_path "$cwd_canon")"
      if atw_session_exists "$cwd_sess"; then
        printf '%s\n' "$cwd_sess"
        return 0
      fi
    fi
    return 1
  fi

  # 2. Exact session name match
  if atw_session_exists "$query" && atw_is_managed_session "$query"; then
    printf '%s\n' "$query"
    return 0
  fi
  if atw_session_exists "atw-${query}"; then
    printf '%s\n' "atw-${query}"
    return 0
  fi

  # 3. Directory path match
  local dir_canon=""
  if dir_canon="$(atw_canonical_dir "$query" 2>/dev/null)"; then
    local path_sess
    path_sess="$(atw_session_name_for_path "$dir_canon")"
    if atw_session_exists "$path_sess"; then
      printf '%s\n' "$path_sess"
      return 0
    fi
  fi

  # 4. Workspace ID or unambiguous session substring match (Bash 3.2 `set -u` safe)
  local match_count=0
  local first_match=""
  local match_list=""
  local sname wsid attached wins proot
  while IFS='|' read -r sname wsid attached wins proot; do
    [ -n "$sname" ] || continue
    if [ "$wsid" = "$query" ]; then
      printf '%s\n' "$sname"
      return 0
    fi
    case "$sname" in
      *"$query"*)
        match_count=$((match_count + 1))
        [ -n "$first_match" ] || first_match="$sname"
        match_list="${match_list:+$match_list }${sname}"
        ;;
    esac
  done <<EOF
$(atw_list_managed_sessions_raw)
EOF

  if [ "$match_count" -eq 1 ]; then
    printf '%s\n' "$first_match"
    return 0
  elif [ "$match_count" -gt 1 ]; then
    atw_err "Ambiguous workspace '${query}'; matches: ${match_list}"
    return 1
  fi

  return 1
}

# Connect client to an existing tmux session (works inside and outside tmux)
atw_connect_session() {
  local session="$1"
  local detach_only="${2:-0}"

  if [ "$detach_only" -eq 1 ]; then
    atw_ok "Workspace '${session}' is running in background (attach with: atw attach ${session})."
    return 0
  fi

  if [ -n "${TMUX:-}" ]; then
    atw_tmux switch-client -t "=${session}"
  else
    if [ -t 0 ] || [ "${ATW_FORCE_ATTACH:-0}" = "1" ]; then
      atw_tmux attach-session -t "=${session}"
    else
      atw_ok "Workspace '${session}' ready (non-interactive shell; attach with: atw attach ${session})."
    fi
  fi
}

# Find window ID (`@N`) and pane ID (`%N`) matching `@atw_role=<role>` in a session.
# Uses `|` delimiter so empty tmux user options never collapse fields in `read`.
atw_find_role_target() {
  local session="$1"
  local wanted_role="$2"
  local panes=""
  panes="$(atw_tmux list-panes -s -t "$session" -F '#{window_id}|#{pane_id}|#{@atw_role}|#{@atw_primary_agent}|#{window_name}|#{pane_current_command}' 2>/dev/null || true)"
  [ -n "$panes" ] || return 1

  local wid pid role primary wname pcmd
  local first_role_match=""

  # 1. Exact `@atw_role` match (for `agent`, prefer `@atw_primary_agent == 1`)
  while IFS='|' read -r wid pid role primary wname pcmd; do
    if [ "$role" = "$wanted_role" ]; then
      if [ "$wanted_role" = "agent" ] && [ "$primary" = "1" ]; then
        printf '%s|%s\n' "$wid" "$pid"
        return 0
      fi
      if [ -z "$first_role_match" ]; then
        first_role_match="${wid}|${pid}"
      fi
    fi
  done <<EOF
$panes
EOF

  if [ -n "$first_role_match" ]; then
    printf '%s\n' "$first_role_match"
    return 0
  fi

  # 2. Fallback by window name if user manually created/renamed a window
  while IFS='|' read -r wid pid role primary wname pcmd; do
    if [ "$wname" = "$wanted_role" ]; then
      printf '%s|%s\n' "$wid" "$pid"
      return 0
    fi
  done <<EOF
$panes
EOF

  # 3. Fallback by active foreground process if user manually launched the tool in an untagged pane
  local expected_proc=""
  case "$wanted_role" in
    agent)  expected_proc="agy" ;;
    git)    expected_proc="lazygit" ;;
    files)  expected_proc="yazi" ;;
    editor) expected_proc="nvim" ;;
  esac
  if [ -n "$expected_proc" ]; then
    while IFS='|' read -r wid pid role primary wname pcmd; do
      if [ "$pcmd" = "$expected_proc" ]; then
        printf '%s|%s\n' "$wid" "$pid"
        return 0
      fi
    done <<EOF
$panes
EOF
  fi

  return 1
}

# Focus a specific role (`agent`, `files`, `git`, `editor`, `shell`) in a session
atw_focus_role_in_session() {
  local session="$1"
  local role="$2"
  local target=""
  if ! target="$(atw_find_role_target "$session" "$role")"; then
    atw_err "Could not locate '${role}' pane/window in workspace '${session}'."
    return 1
  fi
  local wid="${target%%|*}"
  local pid="${target#*|}"
  atw_tmux select-window -t "$wid"
  # If target window is currently zoomed on another pane, unzoom first so target pane is visible
  local zoomed_and_other=""
  zoomed_and_other="$(atw_tmux display-message -p -t "$wid" '#{window_zoomed_flag}|#{pane_id}' 2>/dev/null || true)"
  if [ "${zoomed_and_other%%|*}" = "1" ] && [ "${zoomed_and_other#*|}" != "$pid" ]; then
    atw_tmux resize-pane -Z -t "$wid" 2>/dev/null || true
  fi
  atw_tmux select-pane -t "$pid"
  return 0
}

# Internal helper called by tmux prefix bindings (`atw focus-pane <role>`)
atw_cmd_focus_pane() {
  local role="${1:-agent}"
  local session="${2:-}"
  atw_require_tmux || exit 1
  if [ -z "$session" ]; then
    session="$(atw_resolve_existing_session "")" || atw_die "Not inside or matching an active ATW workspace."
  fi
  atw_focus_role_in_session "$session" "$role"
}

# `atw list` command
atw_cmd_list() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help)
        printf 'Usage: atw list\n'
        return 0
        ;;
      *)
        atw_die "Unknown option for 'atw list': $1"
        ;;
    esac
    shift
  done

  atw_require_tmux || exit 1

  local rows=""
  rows="$(atw_list_managed_sessions_raw)"
  if [ -z "$rows" ]; then
    atw_info "No active ATW workspaces."
    return 0
  fi

  printf '%-28s %-10s %-10s %-8s %s\n' "SESSION" "ID" "STATE" "WINDOWS" "PROJECT"
  printf '%-28s %-10s %-10s %-8s %s\n' "-------" "--" "-----" "-------" "-------"

  local sname wsid attached wins proot state
  while IFS='|' read -r sname wsid attached wins proot; do
    [ -n "$sname" ] || continue
    if [ "${attached:-0}" -gt 0 ] 2>/dev/null; then
      state="attached"
    else
      state="detached"
    fi
    printf '%-28s %-10s %-10s %-8s %s\n' "$sname" "$wsid" "$state" "$wins" "$proot"
  done <<EOF
$rows
EOF
}

# `atw attach [session|path]` command
atw_cmd_attach() {
  local query=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help)
        printf 'Usage: atw attach [session|project-path]\n'
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw attach': $1"
        ;;
      *)
        query="$1"
        ;;
    esac
    shift
  done

  atw_require_tmux || exit 1

  local session=""
  if [ -n "$query" ]; then
    session="$(atw_resolve_existing_session "$query")" || \
      atw_die "No active ATW workspace found for '${query}'. Use 'atw open ${query}' to create one."
  else
    if ! session="$(atw_resolve_existing_session "" 2>/dev/null)"; then
      local rows
      rows="$(atw_list_managed_sessions_raw)"
      if [ -z "$rows" ]; then
        atw_die "No active ATW workspaces to attach. Run 'atw open [path]' first."
      fi
      local count
      count="$(printf '%s\n' "$rows" | grep -c '^' || echo 0)"
      if [ "$count" -eq 1 ]; then
        session="${rows%%|*}"
      elif atw_has_cmd "$ATW_CFG_BIN_FZF" && [ -t 0 ]; then
        local picked=""
        picked="$(printf '%s\n' "$rows" | "$ATW_CFG_BIN_FZF" --delimiter='|' --prompt="ATW workspace> " --with-nth=1,2,5 || true)"
        [ -n "$picked" ] || return 0
        session="${picked%%|*}"
      else
        atw_err "Multiple ATW workspaces are running; specify one:"
        atw_cmd_list >&2
        exit 1
      fi
    fi
  fi

  atw_connect_session "$session" 0
}

# `atw stop [session|path] [--yes]` command
atw_cmd_stop() {
  local query=""
  local assume_yes=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -y|--yes)
        assume_yes=1
        ;;
      -h|--help)
        printf 'Usage: atw stop [session|project-path] [--yes]\n'
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw stop': $1"
        ;;
      *)
        query="$1"
        ;;
    esac
    shift
  done

  atw_require_tmux || exit 1

  local session=""
  session="$(atw_resolve_existing_session "$query")" || \
    atw_die "No active ATW workspace found${query:+ matching '${query}'}."

  if ! atw_is_managed_session "$session"; then
    atw_die "Refusing to stop non-ATW tmux session '${session}'."
  fi

  local proot=""
  proot="$(atw_tmux show-options -t "$session" -qv @atw_project_root 2>/dev/null || true)"

  if [ "$assume_yes" -eq 1 ]; then
    ATW_ASSUME_YES=1
  fi

  if [ "${ATW_ASSUME_YES:-0}" != "1" ] && [ ! -t 0 ]; then
    atw_die "Confirmation required to stop workspace '${session}' in non-interactive mode (pass --yes)."
  fi

  if ! atw_confirm "Stop ATW workspace '${session}'${proot:+ (${proot})}?"; then
    atw_info "Cancelled; workspace '${session}' left running."
    return 0
  fi

  atw_tmux kill-session -t "=${session}"
  local sock
  sock="$(atw_nvim_socket_for_session "$session")"
  rm -f "$sock" 2>/dev/null || true
  atw_ok "Stopped workspace '${session}'. Other tmux sessions were not affected."
}
