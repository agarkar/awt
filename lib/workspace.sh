#!/usr/bin/env bash
# Core workspace builder, adaptive layout, editor integration, and keybinding setup.

if [ -n "${ATW_WORKSPACE_LOADED:-}" ]; then
  return 0
fi
ATW_WORKSPACE_LOADED=1

# Determine terminal dimensions (falls back cleanly when headless)
atw_detect_dimensions() {
  local cols="${ATW_TERM_COLS:-${COLUMNS:-}}"
  local lines="${ATW_TERM_LINES:-${LINES:-}}"

  if [ -z "$cols" ] && command -v tput >/dev/null 2>&1 && [ -t 1 ]; then
    cols="$(tput cols 2>/dev/null || true)"
  fi
  if [ -z "$lines" ] && command -v tput >/dev/null 2>&1 && [ -t 1 ]; then
    lines="$(tput lines 2>/dev/null || true)"
  fi

  case "$cols" in ''|*[!0-9]*) cols=140 ;; esac
  case "$lines" in ''|*[!0-9]*) lines=40 ;; esac
  [ "$cols" -gt 0 ] || cols=140
  [ "$lines" -gt 0 ] || lines=40

  printf '%s %s\n' "$cols" "$lines"
}

# Build shell command string for the file explorer pane (Yazi + Neovim opener + shell fallback)
atw_build_files_pane_cmd() {
  local session="$1"
  local q_shell q_atw
  q_shell="$(atw_shell_quote "$ATW_CFG_SHELL")"
  q_atw="$(atw_shell_quote "$ATW_BIN")"

  if atw_has_cmd "$ATW_CFG_BIN_YAZI"; then
    local q_yazi
    q_yazi="$(atw_shell_quote "$(command -v "$ATW_CFG_BIN_YAZI")")"
    local yazi_cfg_env=""
    local user_yazi_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/yazi"
    # Preserve existing ~/.config/yazi; only supply ATW Yazi defaults when user has none
    if [ ! -e "$user_yazi_dir" ]; then
      local atw_yazi_dir="${ATW_CONFIG_DIR}/yazi"
      [ -d "$atw_yazi_dir" ] || atw_yazi_dir="${ATW_ROOT}/config/yazi"
      if [ -d "$atw_yazi_dir" ]; then
        yazi_cfg_env="YAZI_CONFIG_HOME=$(atw_shell_quote "$atw_yazi_dir") "
      fi
    fi
    printf 'ATW_SESSION=%s EDITOR="%s editor-open" %s%s; exec %s' \
      "$(atw_shell_quote "$session")" "$ATW_BIN" "$yazi_cfg_env" "$q_yazi" "$q_shell"
  else
    printf 'printf "[atw] yazi is not installed; dropping into project shell.\\n"; exec %s' "$q_shell"
  fi
}

# Build shell command string for the primary or secondary Antigravity CLI pane
atw_build_agent_pane_cmd() {
  local extra_flag="${1:-}"
  local extra_arg="${2:-}"
  local q_agy q_shell
  q_agy="$(atw_shell_quote "$(command -v "$ATW_CFG_BIN_AGY")")"
  q_shell="$(atw_shell_quote "$ATW_CFG_SHELL")"

  local cmd="$q_agy"
  if [ -n "$ATW_CFG_AGY_DEFAULT_AGENT" ] && [ "${ATW_AGY_SUPPORTS_AGENT_FLAG:-0}" -eq 1 ]; then
    cmd="${cmd} --agent $(atw_shell_quote "$ATW_CFG_AGY_DEFAULT_AGENT")"
  fi
  if [ -n "$ATW_CFG_AGY_DEFAULT_MODEL" ] && [ "${ATW_AGY_SUPPORTS_MODEL_FLAG:-0}" -eq 1 ]; then
    cmd="${cmd} --model $(atw_shell_quote "$ATW_CFG_AGY_DEFAULT_MODEL")"
  fi
  # Guard against dangerous permission bypass flags in extra_args
  if [ -n "$ATW_CFG_AGY_EXTRA_ARGS" ]; then
    case "$ATW_CFG_AGY_EXTRA_ARGS" in
      *dangerously-skip-permissions*)
        atw_warn "Ignoring '--dangerously-skip-permissions' in config extra_args (approvals must remain interactive)."
        ;;
      *)
        cmd="${cmd} ${ATW_CFG_AGY_EXTRA_ARGS}"
        ;;
    esac
  fi
  if [ -n "$extra_flag" ]; then
    cmd="${cmd} $(atw_shell_quote "$extra_flag")"
  fi
  if [ -n "$extra_arg" ]; then
    cmd="${cmd} $(atw_shell_quote "$extra_arg")"
  fi

  printf '%s; exec %s' "$cmd" "$q_shell"
}

# Build shell command string for the Git review pane (Lazygit with safe Git status fallback)
atw_build_git_pane_cmd() {
  local project_root="$1"
  local q_shell
  q_shell="$(atw_shell_quote "$ATW_CFG_SHELL")"

  local is_git=0
  if command -v git >/dev/null 2>&1 && git -C "$project_root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    is_git=1
  fi

  if [ "$is_git" -eq 1 ] && atw_has_cmd "$ATW_CFG_BIN_LAZYGIT"; then
    local q_lg
    q_lg="$(atw_shell_quote "$(command -v "$ATW_CFG_BIN_LAZYGIT")")"
    printf '%s; exec %s' "$q_lg" "$q_shell"
  elif [ "$is_git" -eq 1 ]; then
    printf 'printf "[atw] lazygit is not installed; showing git status (read-only).\\n\\n"; git status -sb; exec %s' "$q_shell"
  else
    printf 'printf "[atw] Not a Git repository yet (run git init when ready).\\n"; exec %s' "$q_shell"
  fi
}

# Build shell command string for the full-screen editor window (Neovim with --listen socket when supported)
atw_build_editor_window_cmd() {
  local session="$1"
  local q_shell
  q_shell="$(atw_shell_quote "$ATW_CFG_SHELL")"

  if atw_has_cmd "$ATW_CFG_BIN_NVIM"; then
    local q_nvim
    q_nvim="$(atw_shell_quote "$(command -v "$ATW_CFG_BIN_NVIM")")"
    if atw_nvim_supports_remote; then
      local sock
      sock="$(atw_nvim_socket_for_session "$session")"
      rm -f "$sock" 2>/dev/null || true
      printf '%s --listen %s; exec %s' "$q_nvim" "$(atw_shell_quote "$sock")" "$q_shell"
      return 0
    fi
    printf '%s; exec %s' "$q_nvim" "$q_shell"
    return 0
  fi

  local fallback_ed=""
  if fallback_ed="$(atw_resolve_editor)"; then
    printf '%s; exec %s' "$(atw_shell_quote "$fallback_ed")" "$q_shell"
  else
    printf 'printf "[atw] Neovim is not installed; dropping into shell.\\n"; exec %s' "$q_shell"
  fi
}

# Check whether user explicitly bound a key in ~/.tmux.conf or ~/.config/tmux/tmux.conf
atw_user_tmux_conf_binds_key() {
  local key="$1"
  local table="${2:-prefix}"
  local escaped_key="$key"
  case "$key" in
    \?) escaped_key='\?' ;;
    .)  escaped_key='\.' ;;
  esac
  local cfg
  for cfg in "${HOME}/.tmux.conf" "${XDG_CONFIG_HOME:-${HOME}/.config}/tmux/tmux.conf"; do
    if [ -f "$cfg" ]; then
      if [ "$table" = "root" ]; then
        if grep -Eq "^[[:space:]]*bind(-key)?([[:space:]]+-n|[[:space:]]+-T[[:space:]]+root)[[:space:]]+['\"]?${escaped_key}['\"]?([[:space:]]|$)" "$cfg" 2>/dev/null; then
          return 0
        fi
      else
        if grep -Eq "^[[:space:]]*bind(-key)?([[:space:]]+-r)?([[:space:]]+-T[[:space:]]+prefix)?[[:space:]]+['\"]?${escaped_key}['\"]?([[:space:]]|$)" "$cfg" 2>/dev/null; then
          return 0
        fi
      fi
    fi
  done
  return 1
}

# Register one ATW root-table mouse binding safely (gated to ATW sessions; preserves non-ATW behavior)
atw_bind_mouse_key() {
  local key="$1"
  local atw_action="$2"
  local non_atw_fallback="${3:-}"

  [ -n "$key" ] || return 0

  if [ "${ATW_CFG_RESPECT_EXISTING_KEYS}" = "true" ] && atw_user_tmux_conf_binds_key "$key" "root"; then
    atw_warn "Skipping mouse binding '${key}' (already customized in user's tmux config)."
    return 0
  fi

  local cond='#{||:#{==:#{@atw_managed},1},#{m:atw-*,#{session_name}}}'
  if [ -n "$non_atw_fallback" ]; then
    atw_tmux bind-key -T root "$key" if-shell -F "$cond" "$atw_action" "$non_atw_fallback"
  else
    atw_tmux bind-key -T root "$key" if-shell -F "$cond" "$atw_action"
  fi
}

# Register one ATW prefix keybinding safely:
# - Checks ~/.tmux.conf for user conflicts when `respect_existing = true`
# - Uses `if-shell -F` gated on `@atw_managed == 1` OR `atw-*` session name so non-ATW tmux sessions keep stock behavior!
atw_bind_prefix_key() {
  local key="$1"
  local atw_action="$2"
  local non_atw_fallback="${3:-}"

  [ -n "$key" ] || return 0

  if [ "${ATW_CFG_RESPECT_EXISTING_KEYS}" = "true" ] && atw_user_tmux_conf_binds_key "$key"; then
    atw_warn "Skipping Prefix + '${key}' binding (already customized in user's tmux config)."
    return 0
  fi

  local cond='#{||:#{==:#{@atw_managed},1},#{m:atw-*,#{session_name}}}'
  if [ -n "$non_atw_fallback" ]; then
    atw_tmux bind-key -T prefix "$key" if-shell -F "$cond" "$atw_action" "$non_atw_fallback"
  else
    atw_tmux bind-key -T prefix "$key" if-shell -F "$cond" "$atw_action"
  fi
}

# Apply ATW session-scoped tmux options, status bar, theme, and conflict-checked keybindings
atw_apply_tmux_session_config() {
  local session="$1"
  local project_root="$2"
  local project_name
  project_name="$(basename -- "$project_root")"
  local wsid
  wsid="$(atw_workspace_id_for_path "$project_root")"

  # Tag session metadata (note: tmux set-option takes `-t <session>` without `=`; `=name` fails on set-option in tmux 3.3+)
  atw_tmux set-option -t "$session" -q @atw_managed "1"
  atw_tmux set-option -t "$session" -q @atw_project_root "$project_root"
  atw_tmux set-option -t "$session" -q @atw_project_name "$project_name"
  atw_tmux set-option -t "$session" -q @atw_workspace_id "$wsid"
  atw_tmux set-environment -t "$session" ATW_SESSION "$session"
  atw_tmux set-environment -t "$session" ATW_PROJECT_ROOT "$project_root"

  # Source optional ATW tmux.conf (user override in ~/.config/atw/tmux.conf, else bundled config/tmux.conf)
  local atw_tmux_conf="${ATW_CONFIG_DIR}/tmux.conf"
  [ -f "$atw_tmux_conf" ] || atw_tmux_conf="${ATW_ROOT}/config/tmux.conf"
  if [ -f "$atw_tmux_conf" ]; then
    atw_tmux source-file "$atw_tmux_conf" >/dev/null 2>&1 || true
  fi

  # Source optional theme file
  if [ -n "${ATW_CFG_THEME:-}" ]; then
    local theme_file="${ATW_CONFIG_DIR}/themes/${ATW_CFG_THEME}.conf"
    [ -f "$theme_file" ] || theme_file="${ATW_ROOT}/config/themes/${ATW_CFG_THEME}.conf"
    if [ -f "$theme_file" ]; then
      atw_tmux source-file "$theme_file" >/dev/null 2>&1 || true
    fi
  fi

  # Apply session-scoped mouse mode (never alters global `mouse` for non-ATW sessions)
  if [ "${ATW_CFG_MOUSE_ENABLED}" = "true" ]; then
    atw_tmux set-option -t "$session" -q mouse "on"
  elif [ "${ATW_CFG_MOUSE_ENABLED}" = "false" ]; then
    atw_tmux set-option -t "$session" -q mouse "off"
  fi

  # Apply session-scoped status bar (Phase 4) if enabled
  if declare -F atw_configure_session_statusbar >/dev/null 2>&1; then
    atw_configure_session_statusbar "$session" "$project_root" "$project_name" "$wsid"
  fi

  local q_atw
  q_atw="$(atw_shell_quote "$ATW_BIN")"

  # Configure conflict-checked Prefix keybindings (gated to ATW sessions)
  if [ "${ATW_CFG_KEYS_ENABLED}" = "true" ]; then
    atw_bind_prefix_key "$ATW_CFG_KEY_AGENT"     "run-shell -b \"${q_atw} focus-pane agent '#{session_name}'\"" ""
    atw_bind_prefix_key "$ATW_CFG_KEY_FILES"     "run-shell -b \"${q_atw} focus-pane files '#{session_name}'\"" "command-prompt \"find-window -Z -- '%%'\""
    atw_bind_prefix_key "$ATW_CFG_KEY_GIT"       "run-shell -b \"${q_atw} focus-pane git '#{session_name}'\"" ""
    atw_bind_prefix_key "$ATW_CFG_KEY_EDITOR"    "run-shell -b \"${q_atw} focus-pane editor '#{session_name}'\"" ""
    atw_bind_prefix_key "$ATW_CFG_KEY_SHELL"     "run-shell -b \"${q_atw} focus-pane shell '#{session_name}'\"" "choose-tree -Zs"
    atw_bind_prefix_key "$ATW_CFG_KEY_NEW_AGENT" "run-shell -b \"${q_atw} new-agent-window '#{session_name}'\"" "next-window"
    atw_bind_prefix_key "$ATW_CFG_KEY_HELP"      "display-popup -E -w 78 -h 24 \"${q_atw} help keys; printf '\\nPress Enter to close...'; read -r _\"" "list-keys"
    atw_bind_prefix_key "$ATW_CFG_KEY_STOP"      "confirm-before -p \"Stop ATW workspace '#{session_name}'? (y/n)\" \"run-shell '${ATW_BIN} stop #{session_name} --yes'\"" ""
    if [ "$ATW_CFG_KEY_DETACH" != "d" ]; then
      atw_bind_prefix_key "$ATW_CFG_KEY_DETACH" "detach-client" ""
    fi
  fi

  # Configure conflict-checked Mouse bindings (gated to ATW sessions)
  if [ "${ATW_CFG_MOUSE_ENABLED}" = "true" ] && [ "${ATW_CFG_MOUSE_SHORTCUTS}" = "true" ]; then
    # Click `[ ATW <project> ]` left status badge -> open ATW Workspace Quick Menu
    atw_bind_mouse_key "MouseDown1StatusLeft"  "run-shell -b \"${q_atw} menu '#{session_name}'\"" ""
    # Middle-click `[ ATW <project> ]` left status badge -> instant 1-click jump to primary Antigravity agent
    atw_bind_mouse_key "MouseDown2StatusLeft"  "run-shell -b \"${q_atw} focus-pane agent '#{session_name}'\"" ""
    # Right-click left or right status bar -> open ATW Workspace Quick Menu
    atw_bind_mouse_key "MouseDown3StatusLeft"  "run-shell -b \"${q_atw} menu '#{session_name}'\"" "switch-client -n"
    atw_bind_mouse_key "MouseDown3StatusRight" "run-shell -b \"${q_atw} menu '#{session_name}'\"" ""
    # Click right status bar: rightmost `[⤢]` / `[⤡]` icon toggles fullscreen zoom; left of icon focuses Lazygit
    local right_click_action="if-shell -F '#{e|>=:#{mouse_x},#{e|-:#{client_width},6}}' 'resize-pane -Z' \"run-shell -b \\\"${q_atw} focus-pane git '#{session_name}'\\\"\""
    atw_bind_mouse_key "MouseDown1StatusRight"   "$right_click_action" ""
    atw_bind_mouse_key "SecondClick1StatusRight" "if-shell -F '#{e|>=:#{mouse_x},#{e|-:#{client_width},6}}' 'resize-pane -Z'" ""
    atw_bind_mouse_key "DoubleClick1StatusRight" "if-shell -F '#{e|>=:#{mouse_x},#{e|-:#{client_width},6}}' 'resize-pane -Z'" ""
    # Double-click any pane divider border -> toggle full-screen pane zoom
    atw_bind_mouse_key "DoubleClick1Border"    "resize-pane -Z" ""
  fi
}

# Create a fresh 3-window ATW workspace session for a canonical project path
atw_create_workspace_session() {
  local session="$1"
  local project_root="$2"

  atw_verify_agy_capabilities || true

  local dims cols lines
  dims="$(atw_detect_dimensions)"
  cols="${dims%% *}"
  lines="${dims#* }"

  local files_cmd agent_cmd git_cmd editor_cmd shell_cmd
  files_cmd="$(atw_build_files_pane_cmd "$session")"
  agent_cmd="$(atw_build_agent_pane_cmd)"
  git_cmd="$(atw_build_git_pane_cmd "$project_root")"
  editor_cmd="$(atw_build_editor_window_cmd "$session")"
  shell_cmd="exec $(atw_shell_quote "$ATW_CFG_SHELL")"

  # Window 1: workspace
  # Decide layout mode based on terminal dimensions to prevent tiny unreadable panes
  local right_width_pct=$((100 - ATW_CFG_FILES_WIDTH_PCT))

  if [ "$cols" -ge "$ATW_CFG_MIN_COLS" ] && [ "$lines" -ge "$ATW_CFG_MIN_LINES" ]; then
    # Standard 3-pane workspace layout:
    #   Left (~25% width): Yazi file explorer
    #   Upper-right (~75% width, ~70% height): Antigravity CLI (`agy`)
    #   Lower-right (~75% width, ~30% height): Lazygit
    local files_pane
    files_pane="$(atw_tmux new-session -d -P -F '#{pane_id}' -s "$session" -n "workspace" -x "$cols" -y "$lines" -c "$project_root" "$files_cmd")"
    atw_tmux set-option -p -t "$files_pane" -q @atw_role "files"

    local agent_pane
    agent_pane="$(atw_tmux split-window -h -P -F '#{pane_id}' -t "$files_pane" -p "$right_width_pct" -c "$project_root" "$agent_cmd")"
    atw_tmux set-option -p -t "$agent_pane" -q @atw_role "agent"
    atw_tmux set-option -p -t "$agent_pane" -q @atw_primary_agent "1"

    local git_pane
    git_pane="$(atw_tmux split-window -v -P -F '#{pane_id}' -t "$agent_pane" -p "$ATW_CFG_GIT_HEIGHT_PCT" -c "$project_root" "$git_cmd")"
    atw_tmux set-option -p -t "$git_pane" -q @atw_role "git"
  else
    # Compact terminal fallback: avoid tiny panes by giving each tool generous dimensions
    atw_info "Compact terminal (${cols}x${lines}) detected; adapting layout to avoid tiny panes."
    local agent_pane
    agent_pane="$(atw_tmux new-session -d -P -F '#{pane_id}' -s "$session" -n "workspace" -x "$cols" -y "$lines" -c "$project_root" "$agent_cmd")"
    atw_tmux set-option -p -t "$agent_pane" -q @atw_role "agent"
    atw_tmux set-option -p -t "$agent_pane" -q @atw_primary_agent "1"

    if [ "$lines" -ge 24 ]; then
      local git_pane
      git_pane="$(atw_tmux split-window -v -P -F '#{pane_id}' -t "$agent_pane" -p "$ATW_CFG_GIT_HEIGHT_PCT" -c "$project_root" "$git_cmd")"
      atw_tmux set-option -p -t "$git_pane" -q @atw_role "git"
    else
      local git_win_pane
      git_win_pane="$(atw_tmux new-window -d -P -F '#{pane_id}' -t "${session}:" -n "git" -c "$project_root" "$git_cmd")"
      atw_tmux set-option -p -t "$git_win_pane" -q @atw_role "git"
    fi

    local files_win_pane
    files_win_pane="$(atw_tmux new-window -d -P -F '#{pane_id}' -t "${session}:" -n "files" -c "$project_root" "$files_cmd")"
    atw_tmux set-option -p -t "$files_win_pane" -q @atw_role "files"
  fi

  # Window 2: editor (full-screen Neovim)
  local editor_pane
  editor_pane="$(atw_tmux new-window -d -P -F '#{pane_id}' -t "${session}:" -n "editor" -c "$project_root" "$editor_cmd")"
  atw_tmux set-option -p -t "$editor_pane" -q @atw_role "editor"

  # Window 3: shell (build/test/debug terminal)
  local shell_pane
  shell_pane="$(atw_tmux new-window -d -P -F '#{pane_id}' -t "${session}:" -n "shell" -c "$project_root" "$shell_cmd")"
  atw_tmux set-option -p -t "$shell_pane" -q @atw_role "shell"

  # Configure status bar & keybindings for this session
  atw_apply_tmux_session_config "$session" "$project_root"

  # Default initial focus: workspace window -> primary Antigravity agent pane
  atw_focus_role_in_session "$session" "agent" >/dev/null 2>&1 || true
}

# `atw editor-open <file...>` — documented Neovim remote-control opener invoked by Yazi
# Opens selected file(s) in the existing workspace Neovim window via `--server <sock> --remote`
# when supported; falls back cleanly to a standalone editor instance without simulated keystrokes.
atw_cmd_editor_open() {
  if [ $# -eq 0 ]; then
    atw_die "Usage: atw editor-open <file...>"
  fi

  local canon_files=()
  local arg cf
  for arg in "$@"; do
    [ -n "$arg" ] || continue
    if [ -d "$(atw_expand_tilde "$arg")" ]; then
      cf="$(atw_canonical_dir "$arg")"
    else
      cf="$(atw_canonical_file "$arg" 2>/dev/null || printf '%s' "$arg")"
    fi
    canon_files+=("$cf")
  done

  if [ "${#canon_files[@]}" -eq 0 ]; then
    return 0
  fi

  local session="${ATW_SESSION:-}"
  if [ -z "$session" ] && [ -n "${TMUX:-}" ] && atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    session="$(atw_tmux display-message -p '#{session_name}' 2>/dev/null || true)"
  fi

  if [ -n "$session" ] && atw_has_cmd "$ATW_CFG_BIN_NVIM" && atw_nvim_supports_remote; then
    local sock
    sock="$(atw_nvim_socket_for_session "$session")"
    if [ -S "$sock" ]; then
      # Probe socket liveness with `--headless --remote-expr` first so a stale socket never hangs locally
      if "$ATW_CFG_BIN_NVIM" --headless --server "$sock" --remote-expr "1" >/dev/null 2>&1; then
        if "$ATW_CFG_BIN_NVIM" --server "$sock" --remote "${canon_files[@]}" >/dev/null 2>&1; then
          if atw_has_cmd "$ATW_CFG_BIN_TMUX" && atw_session_exists "$session"; then
            atw_focus_role_in_session "$session" "editor" >/dev/null 2>&1 || true
          fi
          return 0
        fi
      else
        rm -f "$sock" 2>/dev/null || true
      fi
    fi
  fi

  # Fallback: if inside an ATW tmux session whose Neovim server was closed, open in a full-screen editor window
  local ed=""
  ed="$(atw_resolve_editor)" || atw_die "No editor found (install neovim or set EDITOR)."

  if [ -n "$session" ] && atw_has_cmd "$ATW_CFG_BIN_TMUX" && atw_session_exists "$session" && [ -n "${TMUX:-}" ]; then
    local q_ed cmd_str f
    q_ed="$(atw_shell_quote "$ed")"
    cmd_str="$q_ed"
    if [ "$(basename -- "$ed")" = "nvim" ] && atw_nvim_supports_remote; then
      local new_sock
      new_sock="$(atw_nvim_socket_for_session "$session")"
      rm -f "$new_sock" 2>/dev/null || true
      cmd_str="${cmd_str} --listen $(atw_shell_quote "$new_sock")"
    fi
    for f in "${canon_files[@]}"; do
      cmd_str="${cmd_str} $(atw_shell_quote "$f")"
    done
    cmd_str="${cmd_str}; exec $(atw_shell_quote "$ATW_CFG_SHELL")"
    local epane
    epane="$(atw_tmux new-window -P -F '#{pane_id}' -t "${session}:" -n "editor" -c "$(dirname -- "${canon_files[0]}")" "$cmd_str")"
    atw_tmux set-option -p -t "$epane" -q @atw_role "editor"
    return 0
  fi

  "$ed" "${canon_files[@]}"
}

# `atw open [path] [--detach]`
atw_cmd_open() {
  local raw_path="."
  local path_set=0
  local detach_only=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -d|--detach|--no-attach)
        detach_only=1
        ;;
      -h|--help)
        printf 'Usage: atw open [project-path] [--detach]\n'
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw open': $1"
        ;;
      *)
        if [ "$path_set" -eq 1 ]; then
          atw_die "Unexpected extra argument '$1' (wrap paths containing spaces in quotes)."
        fi
        raw_path="$1"
        path_set=1
        ;;
    esac
    shift
  done

  local project_root=""
  if ! project_root="$(atw_canonical_dir "$raw_path")"; then
    atw_die "Project directory does not exist: ${raw_path}"
  fi

  atw_require_workspace_deps || exit 1

  local session
  session="$(atw_session_name_for_path "$project_root")"

  if atw_session_exists "$session"; then
    atw_info "Reconnecting to existing workspace '${session}' (${project_root})..."
    atw_apply_tmux_session_config "$session" "$project_root"
    atw_connect_session "$session" "$detach_only"
    return 0
  fi

  atw_info "Creating workspace '${session}' for ${project_root}..."
  atw_create_workspace_session "$session" "$project_root"
  atw_connect_session "$session" "$detach_only"
}

# `atw reload [session|path]` — re-apply ATW keybindings, metadata, and status bar to running workspace(s)
atw_cmd_reload() {
  local query="${1:-}"
  if [ "$query" = "-h" ] || [ "$query" = "--help" ]; then
    printf 'Usage: atw reload [session|project-path]\n'
    return 0
  fi
  atw_require_tmux || exit 1

  local session=""
  if session="$(atw_resolve_existing_session "$query" 2>/dev/null)"; then
    local project_root=""
    project_root="$(atw_tmux show-options -t "$session" -qv @atw_project_root 2>/dev/null || true)"
    if [ -z "$project_root" ]; then
      project_root="$(atw_tmux list-panes -s -t "$session" -F '#{pane_current_path}' 2>/dev/null | head -n 1 || pwd -P)"
    fi
    atw_apply_tmux_session_config "$session" "$project_root"
    atw_ok "Reloaded ATW keybindings and status bar for '${session}'."
    return 0
  fi

  if [ -z "$query" ]; then
    local rows=""
    rows="$(atw_list_managed_sessions_raw)"
    if [ -n "$rows" ]; then
      local sname wsid attached wins proot
      while IFS='|' read -r sname wsid attached wins proot; do
        [ -n "$sname" ] || continue
        if [ -z "$proot" ] || [ "$proot" = "-" ]; then
          proot="$(atw_tmux list-panes -s -t "$sname" -F '#{pane_current_path}' 2>/dev/null | head -n 1 || pwd -P)"
        fi
        atw_apply_tmux_session_config "$sname" "$proot"
        atw_ok "Reloaded ATW keybindings and status bar for '${sname}'."
      done <<EOF
$rows
EOF
      return 0
    fi
  fi

  atw_die "No active ATW workspace found${query:+ matching '${query}'}."
}

# `atw menu [session]` — open interactive tmux context menu at mouse/status position
atw_cmd_menu() {
  local session="${1:-}"
  atw_require_tmux || exit 1
  if [ -z "$session" ]; then
    session="$(atw_resolve_existing_session "")" || atw_die "No active ATW workspace found."
  fi

  local q_atw q_sess
  q_atw="$(atw_shell_quote "$ATW_BIN")"
  q_sess="$(atw_shell_quote "$session")"

  atw_tmux display-menu -T "#[align=centre,bold] ATW Workspace " -x M -y W \
    "Focus Agent (agy)"       "${ATW_CFG_KEY_AGENT}"     "run-shell -b \"${q_atw} focus-pane agent ${q_sess}\"" \
    "Focus Files (Yazi)"      "${ATW_CFG_KEY_FILES}"     "run-shell -b \"${q_atw} focus-pane files ${q_sess}\"" \
    "Focus Git (Lazygit)"     "${ATW_CFG_KEY_GIT}"       "run-shell -b \"${q_atw} focus-pane git ${q_sess}\"" \
    "Editor Window (Neovim)"  "${ATW_CFG_KEY_EDITOR}"    "run-shell -b \"${q_atw} focus-pane editor ${q_sess}\"" \
    "Shell Window"            "${ATW_CFG_KEY_SHELL}"     "run-shell -b \"${q_atw} focus-pane shell ${q_sess}\"" \
    "" \
    "Toggle Pane Zoom"        "z"                        "resize-pane -Z" \
    "New Agent Window"        "${ATW_CFG_KEY_NEW_AGENT}" "run-shell -b \"${q_atw} new-agent-window ${q_sess}\"" \
    "Shortcuts Help"          "?"                        "display-popup -E -w 78 -h 24 \"${q_atw} help keys; printf '\\nPress Enter to close...'; read -r _\"" \
    "" \
    "Detach Workspace"        "${ATW_CFG_KEY_DETACH}"    "detach-client" \
    "Stop Workspace..."       "${ATW_CFG_KEY_STOP}"      "confirm-before -p \"Stop ATW workspace '${session}'? (y/n)\" \"run-shell '${ATW_BIN} stop ${session} --yes'\""
}
