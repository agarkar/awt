#!/usr/bin/env bash
# Lightweight, session-scoped tmux status line for ATW.
# Displays ONLY verified metadata: project name, workspace ID, active window,
# Git branch, working-tree changed-file count, and live tmux agent pane count.
# Never scrapes terminal panes or fabricates unverified agent/token/approval state.

if [ -n "${ATW_STATUS_LOADED:-}" ]; then
  return 0
fi
ATW_STATUS_LOADED=1

# Configure tmux status options strictly scoped to `-t =<session>`
atw_configure_session_statusbar() {
  local session="$1"
  local project_root="$2"
  local project_name="$3"
  local wsid="$4"

  if [ "${ATW_CFG_STATUS_ENABLED}" != "true" ]; then
    return 0
  fi

  local q_atw q_sess
  q_atw="$(atw_shell_quote "$ATW_BIN")"
  q_sess="$(atw_shell_quote "$session")"

  local t_bg t_fg t_acc t_acc_fg t_bbg t_bfg
  t_bg="${ATW_THEME_BG:-$(atw_tmux show-options -gqv @atw_theme_bg 2>/dev/null || true)}"
  t_fg="${ATW_THEME_FG:-$(atw_tmux show-options -gqv @atw_theme_fg 2>/dev/null || true)}"
  t_acc="${ATW_THEME_ACCENT:-$(atw_tmux show-options -gqv @atw_theme_accent 2>/dev/null || true)}"
  t_acc_fg="${ATW_THEME_ACCENT_FG:-$(atw_tmux show-options -gqv @atw_theme_accent_fg 2>/dev/null || true)}"
  t_bbg="${ATW_THEME_BADGE_BG:-$(atw_tmux show-options -gqv @atw_theme_badge_bg 2>/dev/null || true)}"
  t_bfg="${ATW_THEME_BADGE_FG:-$(atw_tmux show-options -gqv @atw_theme_badge_fg 2>/dev/null || true)}"

  atw_tmux set-option -t "$session" -q status "on"
  atw_tmux set-option -t "$session" -q status-interval "${ATW_CFG_STATUS_INTERVAL}"
  atw_tmux set-option -t "$session" -q status-left-length "56"
  atw_tmux set-option -t "$session" -q status-right-length "88"
  atw_tmux set-option -t "$session" -q status-style "bg=${t_bg:-colour236},fg=${t_fg:-colour252}"
  atw_tmux set-option -t "$session" -q window-status-format " #I:#W "
  atw_tmux set-option -t "$session" -q window-status-current-format "#[bg=${t_acc:-colour39},fg=${t_acc_fg:-colour232},bold] #I:#W* #[default]"

  local left_seg="#[bg=${t_bbg:-colour24},fg=${t_bfg:-colour255},bold] ATW #[default] #[bold]${project_name}#[default]"
  if [ "${ATW_CFG_STATUS_SHOW_WORKSPACE_ID}" = "true" ]; then
    left_seg="${left_seg} #[fg=colour244][${wsid}]#[default] "
  else
    left_seg="${left_seg} "
  fi

  # Clickable fullscreen expand `[⤢]` / restore `[⤡]` button rendered at far-right 5 columns
  local zoom_badge='#{?window_zoomed_flag,#[bg=colour214]#[fg=colour232]#[bold] [⤡] #[default],#[bg=colour238]#[fg=colour255]#[bold] [⤢] #[default]}'

  atw_tmux set-option -t "$session" -q status-left "$left_seg"
  atw_tmux set-option -t "$session" -q status-right "#(${q_atw} status-render right ${q_sess})${zoom_badge}"
}

# Render dynamic status segment (`atw status-render <left|right> <session>`)
atw_cmd_status_render() {
  local side="${1:-right}"
  local session="${2:-}"

  local project_root=""
  local project_name=""
  local wsid=""

  if [ -n "$session" ] && atw_has_cmd "$ATW_CFG_BIN_TMUX" && atw_session_exists "$session"; then
    project_root="$(atw_tmux show-options -t "$session" -qv @atw_project_root 2>/dev/null || true)"
    project_name="$(atw_tmux show-options -t "$session" -qv @atw_project_name 2>/dev/null || true)"
    wsid="$(atw_tmux show-options -t "$session" -qv @atw_workspace_id 2>/dev/null || true)"
  fi

  if [ -z "$project_root" ]; then
    project_root="${ATW_PROJECT_ROOT:-$(pwd -P 2>/dev/null || echo .)}"
  fi
  [ -n "$project_name" ] || project_name="$(basename -- "$project_root")"
  [ -n "$wsid" ] || wsid="$(atw_workspace_id_for_path "$project_root")"

  if [ "$side" = "left" ]; then
    if [ "${ATW_CFG_STATUS_SHOW_WORKSPACE_ID}" = "true" ]; then
      printf 'ATW %s [%s]' "$project_name" "$wsid"
    else
      printf 'ATW %s' "$project_name"
    fi
    return 0
  fi

  local parts=()

  # 1. Verified Git metadata (branch + changed-file count, read-only & lock-free)
  if [ "${ATW_CFG_STATUS_SHOW_GIT}" = "true" ] && [ -d "$project_root" ] && atw_git_is_repo "$project_root"; then
    local branch changed
    branch="$(atw_git_branch "$project_root" 2>/dev/null || echo "-")"
    changed="$(atw_git_changed_count "$project_root" 2>/dev/null || echo "0")"
    if [ "$changed" -gt 0 ] 2>/dev/null; then
      parts+=("git:${branch} (~${changed})")
    else
      parts+=("git:${branch} (clean)")
    fi
  fi

  # 2. Live tmux agent pane count (verified tmux metadata)
  if [ -n "$session" ] && atw_has_cmd "$ATW_CFG_BIN_TMUX" && atw_session_exists "$session"; then
    local agent_cnt
    agent_cnt="$(atw_count_session_agent_panes "$session" 2>/dev/null || echo 0)"
    if [ "$agent_cnt" -gt 1 ] 2>/dev/null; then
      parts+=("agents:${agent_cnt}")
    fi

    local active_win=""
    active_win="$(atw_tmux display-message -p -t "$session" '#{window_name}' 2>/dev/null || true)"
    if [ -n "$active_win" ]; then
      parts+=("win:${active_win}")
    fi
  fi

  local joined=""
  local item
  for item in ${parts[@]+"${parts[@]}"}; do
    if [ -z "$joined" ]; then
      joined="$item"
    else
      joined="${joined} | ${item}"
    fi
  done

  if [ -n "$joined" ]; then
    printf ' %s ' "$joined"
  fi
}
