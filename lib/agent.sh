#!/usr/bin/env bash
# Antigravity CLI (`agy`) session navigation, multi-agent windows, native resume, and approvals.
# Strictly uses verified public `agy` CLI flags and native TUI interaction:
# - Never reverse-engineers private conversation stores
# - Never scrapes terminal output or fabricates pending approval counts
# - Never auto-approves or injects synthetic approval keystrokes

if [ -n "${ATW_AGENT_LOADED:-}" ]; then
  return 0
fi
ATW_AGENT_LOADED=1

# List live `@atw_role=agent` panes in an ATW tmux session (pipe-delimited):
# window_index | window_name | window_id | pane_id | primary_flag | current_cmd
atw_list_session_agent_panes() {
  local session="$1"
  local raw=""
  raw="$(atw_tmux list-panes -s -t "$session" -F '#{window_index}|#{window_name}|#{window_id}|#{pane_id}|#{@atw_role}|#{@atw_primary_agent}|#{pane_current_command}' 2>/dev/null || true)"
  [ -n "$raw" ] || return 0

  local widx wname wid pid role primary pcmd
  while IFS='|' read -r widx wname wid pid role primary pcmd; do
    if [ "$role" = "agent" ] || [ "$pcmd" = "agy" ]; then
      printf '%s|%s|%s|%s|%s|%s\n' \
        "$widx" "$wname" "$wid" "$pid" "${primary:-0}" "${pcmd:--}"
    fi
  done <<EOF
$raw
EOF
}

# Count live `@atw_role=agent` panes in a session
atw_count_session_agent_panes() {
  local session="$1"
  local rows=""
  rows="$(atw_list_session_agent_panes "$session")"
  if [ -z "$rows" ]; then
    printf '0\n'
  else
    printf '%s\n' "$rows" | grep -c '^' || printf '0\n'
  fi
}

# Spawn an additional Antigravity agent window inside an existing ATW session
# without interfering with the primary workspace agent.
atw_spawn_agent_window() {
  local session="$1"
  local window_label="${2:-}"
  local extra_flag="${3:-}"
  local extra_arg="${4:-}"

  atw_verify_agy_capabilities || atw_die "Required 'agy' binary (${ATW_CFG_BIN_AGY}) is not available."

  local project_root=""
  project_root="$(atw_tmux show-options -t "$session" -qv @atw_project_root 2>/dev/null || true)"
  if [ -z "$project_root" ] || [ ! -d "$project_root" ]; then
    project_root="$(pwd -P)"
  fi

  if [ -z "$window_label" ]; then
    local existing_count
    existing_count="$(atw_count_session_agent_panes "$session")"
    window_label="agent-$((existing_count + 1))"
  fi

  local cmd
  cmd="$(atw_build_agent_pane_cmd "$extra_flag" "$extra_arg")"

  local new_pane
  new_pane="$(atw_tmux new-window -P -F '#{pane_id}' -t "${session}:" -n "$window_label" -c "$project_root" "$cmd")"
  atw_tmux set-option -p -t "$new_pane" -q @atw_role "agent"
  atw_tmux set-option -p -t "$new_pane" -q @atw_primary_agent "0"
  printf '%s\n' "$new_pane"
}

# Internal helper bound to `Prefix + n`
atw_cmd_new_agent_window() {
  local session="${1:-}"
  atw_require_workspace_deps || exit 1
  if [ -z "$session" ]; then
    session="$(atw_resolve_existing_session "")" || atw_die "No active ATW workspace found."
  fi
  atw_spawn_agent_window "$session" "" >/dev/null
}

# `atw agent [session|path] [--new] [--detach]`
# Focuses the primary Antigravity agent pane (starting the workspace or recreating a closed agent pane if needed).
atw_cmd_agent() {
  local query=""
  local spawn_new=0
  local detach_only=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -n|--new)
        spawn_new=1
        ;;
      -d|--detach|--no-attach)
        detach_only=1
        ;;
      -h|--help)
        cat <<EOF
Usage: atw agent [session|project-path] [--new] [--detach]

Focuses the primary Antigravity agent pane in the workspace (starting the workspace
if it is not yet running). Pass --new to open an additional agent tmux window.
EOF
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw agent': $1"
        ;;
      *)
        query="$1"
        ;;
    esac
    shift
  done

  atw_require_workspace_deps || exit 1

  local session=""
  if ! session="$(atw_resolve_existing_session "$query" 2>/dev/null)"; then
    local dir="${query:-.}"
    local project_root=""
    project_root="$(atw_canonical_dir "$dir")" || atw_die "Directory or active workspace not found: ${dir}"
    session="$(atw_session_name_for_path "$project_root")"
    atw_info "Starting workspace '${session}' for ${project_root}..."
    atw_create_workspace_session "$session" "$project_root"
    if [ "$spawn_new" -eq 1 ]; then
      atw_spawn_agent_window "$session" "" >/dev/null
    fi
    atw_connect_session "$session" "$detach_only"
    return 0
  fi

  if [ "$spawn_new" -eq 1 ]; then
    atw_spawn_agent_window "$session" "" >/dev/null
    atw_connect_session "$session" "$detach_only"
    return 0
  fi

  # Prefer `@atw_primary_agent == 1`, else any `@atw_role == agent`, else recreate primary agent window
  local rows=""
  rows="$(atw_list_session_agent_panes "$session")"
  if [ -z "$rows" ]; then
    atw_info "No agent pane found in '${session}'; starting a new primary agent window..."
    local recreated
    recreated="$(atw_spawn_agent_window "$session" "agent")"
    atw_tmux set-option -p -t "$recreated" -q @atw_primary_agent "1"
  else
    local target_wid="" target_pid=""
    local widx wname wid pid primary pcmd
    while IFS='|' read -r widx wname wid pid primary pcmd; do
      if [ "$primary" = "1" ]; then
        target_wid="$wid"
        target_pid="$pid"
        break
      fi
      if [ -z "$target_pid" ]; then
        target_wid="$wid"
        target_pid="$pid"
      fi
    done <<EOF
$rows
EOF
    atw_tmux select-window -t "$target_wid"
    atw_tmux select-pane -t "$target_pid"
  fi

  atw_connect_session "$session" "$detach_only"
}

# `atw agents [--conversations] [--definitions] [session|path]`
# Distinguishes:
#   1) Live ATW tmux agent panes/windows in the workspace
#   2) Saved Antigravity conversations (`agy conversations list`)
#   3) Configured Antigravity agent definitions (`agy agents`, optional)
atw_cmd_agents() {
  local query=""
  local show_conversations=1
  local show_definitions=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -c|--conversations)
        show_conversations=1
        ;;
      --no-conversations)
        show_conversations=0
        ;;
      --definitions)
        show_definitions=1
        ;;
      -h|--help)
        cat <<EOF
Usage: atw agents [session|project-path] [--conversations] [--definitions]

Lists active ATW tmux agent panes/windows in the workspace and saved Antigravity
conversations via verified public CLI commands.
Inside a running agy TUI, use '/agents' to inspect subagents and background tasks.
EOF
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw agents': $1"
        ;;
      *)
        query="$1"
        ;;
    esac
    shift
  done

  printf '%s1. Live ATW Workspace Agent Panes (tmux):%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  if atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    local session=""
    if session="$(atw_resolve_existing_session "$query" 2>/dev/null)"; then
      local rows=""
      rows="$(atw_list_session_agent_panes "$session")"
      if [ -z "$rows" ]; then
        printf '  No active agent panes in workspace %s.\n' "$session"
      else
        printf '  %-10s %-16s %-8s %-10s %s\n' "WINDOW" "NAME" "PANE" "ROLE" "PROCESS"
        local widx wname wid pid primary pcmd role_label
        while IFS='|' read -r widx wname wid pid primary pcmd; do
          role_label="secondary"
          [ "$primary" = "1" ] && role_label="primary"
          printf '  %-10s %-16s %-8s %-10s %s\n' "#${widx}" "$wname" "$pid" "$role_label" "$pcmd"
        done <<EOF
$rows
EOF
      fi
    else
      printf '  No active ATW workspace matched%s.\n' "${query:+ '${query}'}"
    fi
  else
    printf '  tmux is not installed; cannot inspect workspace panes.\n'
  fi

  if [ "$show_conversations" -eq 1 ]; then
    printf '\n%s2. Saved Antigravity Conversations (agy conversations list):%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
    if atw_verify_agy_capabilities && [ "$ATW_AGY_SUPPORTS_CONVERSATIONS" -eq 1 ]; then
      "$ATW_CFG_BIN_AGY" conversations list --sort age --limit 10 2>&1 | sed 's/^/  /' || true
    else
      printf '  agy conversations list is unavailable in this environment.\n'
    fi
  fi

  if [ "$show_definitions" -eq 1 ]; then
    printf '\n%s3. Available Antigravity Agent Definitions (agy agents):%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
    if atw_has_cmd "$ATW_CFG_BIN_AGY"; then
      "$ATW_CFG_BIN_AGY" agents 2>&1 | sed 's/^/  /' || true
    else
      printf '  agy is not installed.\n'
    fi
  fi

  printf '\n%sTip:%s Inside an active agy TUI, type %s/agents%s to view subagents or %s/resume%s to switch conversations.\n' \
    "${ATW_C_CYAN}" "${ATW_C_RESET}" "${ATW_C_BOLD}" "${ATW_C_RESET}" "${ATW_C_BOLD}" "${ATW_C_RESET}"
}

# `atw resume [conversation-id] [--list] [--path <dir>] [--detach]`
# Uses verified native `agy --continue` (when no ID is passed) or `agy --resume <id>`
# in a dedicated agent window without killing an already-running primary agent.
atw_cmd_resume() {
  local conv_id=""
  local list_only=0
  local target_dir=""
  local detach_only=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -l|--list)
        list_only=1
        ;;
      -p|--path)
        shift || atw_die "--path requires a directory argument"
        target_dir="$1"
        ;;
      -d|--detach|--no-attach)
        detach_only=1
        ;;
      -h|--help)
        cat <<EOF
Usage: atw resume [conversation-id] [--list] [--path <project-dir>] [--detach]

Invokes verified native Antigravity CLI resume support:
  - With no ID: runs 'agy --continue' to continue the most recent conversation.
  - With <conversation-id>: runs 'agy --resume <conversation-id>'.
  - With --list: lists saved conversations via 'agy conversations list --sort age'.

Opens in a dedicated tmux window when a workspace already has a running primary agent.
EOF
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw resume': $1"
        ;;
      *)
        if [ -z "$conv_id" ]; then
          conv_id="$1"
        else
          atw_die "Unexpected extra argument for 'atw resume': $1"
        fi
        ;;
    esac
    shift
  done

  if ! atw_verify_agy_capabilities; then
    atw_die "Required 'agy' binary (${ATW_CFG_BIN_AGY}) is not installed."
  fi

  if [ "$list_only" -eq 1 ]; then
    if [ "$ATW_AGY_SUPPORTS_CONVERSATIONS" -eq 1 ]; then
      "$ATW_CFG_BIN_AGY" conversations list --sort age
      return 0
    fi
    atw_die "Installed agy version does not expose 'conversations list'; use '/resume' inside agy."
  fi

  local flag=""
  local arg=""
  local win_name="agent-resume"
  if [ -n "$conv_id" ]; then
    if [ "$ATW_AGY_SUPPORTS_RESUME" -ne 1 ]; then
      atw_die "Installed agy version does not advertise '--resume'; open agy and run '/resume'."
    fi
    flag="--resume"
    arg="$conv_id"
    win_name="resume-${conv_id:0:8}"
  else
    if [ "$ATW_AGY_SUPPORTS_CONTINUE" -ne 1 ]; then
      atw_die "Installed agy version does not advertise '--continue'; open agy and run '/resume'."
    fi
    flag="--continue"
  fi

  atw_require_workspace_deps || exit 1

  local session=""
  if ! session="$(atw_resolve_existing_session "$target_dir" 2>/dev/null)"; then
    local dir="${target_dir:-.}"
    local canon=""
    canon="$(atw_canonical_dir "$dir")" || atw_die "Project directory not found: ${dir}"
    session="$(atw_session_name_for_path "$canon")"
    atw_create_workspace_session "$session" "$canon"
  fi

  atw_spawn_agent_window "$session" "$win_name" "$flag" "$arg" >/dev/null
  atw_connect_session "$session" "$detach_only"
}

# `atw approvals [session|path] [--window <index|pane_id>] [--detach]`
# Antigravity CLI is the sole authority for approvals. Because `agy` v1.5.19 exposes
# no external pending-approval metadata API, `atw approvals` focuses the live agent
# pane where native interactive approval prompts appear—never auto-accepting or injecting keys.
atw_cmd_approvals() {
  local query=""
  local target_pane=""
  local detach_only=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -w|--window|--pane)
        shift || atw_die "$1 requires a window/pane identifier"
        target_pane="$1"
        ;;
      -d|--detach|--no-attach)
        detach_only=1
        ;;
      -h|--help)
        cat <<EOF
Usage: atw approvals [session|project-path] [--pane <pane-id>]

Focuses the active Antigravity CLI pane so you can review and respond to native
interactive approval prompts directly.

Safety guarantees:
  - Never auto-approves or injects approval keystrokes
  - Never bypasses Antigravity permission settings
  - Does not fabricate pending approval counts (no external API in agy v1.5.19)
EOF
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw approvals': $1"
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
    atw_die "No active ATW workspace found${query:+ for '${query}'}. Start one with 'atw open'."

  local rows=""
  rows="$(atw_list_session_agent_panes "$session")"
  if [ -z "$rows" ]; then
    atw_die "No active Antigravity agent panes in workspace '${session}'. Run 'atw agent' to start one."
  fi

  local count
  count="$(printf '%s\n' "$rows" | grep -c '^' || echo 1)"

  atw_info "Focusing Antigravity agent pane in '${session}' for native interactive approval review."
  if [ "$count" -gt 1 ]; then
    atw_info "Note: ${count} agent panes are active in '${session}' (use 'atw agents' or tmux windows to inspect others; type '/agents' inside agy for subagent requests)."
  fi

  if [ -n "$target_pane" ]; then
    atw_tmux select-pane -t "$target_pane"
  else
    # Focus primary agent pane (or let user pick with fzf when interactive outside target pane)
    local chosen_wid="" chosen_pid=""
    local widx wname wid pid primary pcmd
    while IFS='|' read -r widx wname wid pid primary pcmd; do
      if [ "$primary" = "1" ]; then
        chosen_wid="$wid"
        chosen_pid="$pid"
        break
      fi
      if [ -z "$chosen_pid" ]; then
        chosen_wid="$wid"
        chosen_pid="$pid"
      fi
    done <<EOF
$rows
EOF
    atw_tmux select-window -t "$chosen_wid"
    atw_tmux select-pane -t "$chosen_pid"
  fi

  atw_connect_session "$session" "$detach_only"
}
