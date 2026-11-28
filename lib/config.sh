#!/usr/bin/env bash
# Lightweight TOML configuration loader and defaults for ATW.
# Preserves user config in ~/.config/atw/config.toml and supports env overrides.

if [ -n "${ATW_CONFIG_LOADED:-}" ]; then
  return 0
fi
ATW_CONFIG_LOADED=1

# Initialize defaults (environment variables take highest precedence over config.toml)
atw_config_init_defaults() {
  ATW_CONFIG_DIR="${ATW_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/atw}"
  ATW_CONFIG_FILE="${ATW_CONFIG_FILE:-${ATW_CONFIG_DIR}/config.toml}"

  # Save pre-existing env overrides before reading config.toml
  local _env_tmux="${ATW_BIN_TMUX:-}"
  local _env_agy="${ATW_BIN_AGY:-}"
  local _env_yazi="${ATW_BIN_YAZI:-}"
  local _env_lazygit="${ATW_BIN_LAZYGIT:-}"
  local _env_nvim="${ATW_BIN_NVIM:-}"
  local _env_fzf="${ATW_BIN_FZF:-}"
  local _env_rg="${ATW_BIN_RG:-}"
  local _env_shell="${ATW_SHELL:-}"
  local _env_root="${ATW_DEFAULT_PROJECT_ROOT:-}"

  # Workspace defaults
  ATW_CFG_PROJECT_ROOT="${HOME}"
  ATW_CFG_SHELL="${SHELL:-/bin/bash}"
  ATW_CFG_EDITOR=""
  ATW_CFG_THEME="default"

  # Layout defaults (workspace window proportions)
  ATW_CFG_LAYOUT_ENABLED="true"
  ATW_CFG_FILES_WIDTH_PCT="25"
  ATW_CFG_GIT_HEIGHT_PCT="30"
  ATW_CFG_MIN_COLS="100"
  ATW_CFG_MIN_LINES="26"

  # Binary path defaults
  ATW_CFG_BIN_TMUX="tmux"
  ATW_CFG_BIN_AGY="agy"
  ATW_CFG_BIN_YAZI="yazi"
  ATW_CFG_BIN_LAZYGIT="lazygit"
  ATW_CFG_BIN_NVIM="nvim"
  ATW_CFG_BIN_FZF="fzf"
  ATW_CFG_BIN_RG="rg"

  # Agent defaults (never auto-skip permissions!)
  ATW_CFG_AGY_DEFAULT_AGENT=""
  ATW_CFG_AGY_DEFAULT_MODEL=""
  ATW_CFG_AGY_EXTRA_ARGS=""

  # Status bar defaults
  ATW_CFG_STATUS_ENABLED="true"
  ATW_CFG_STATUS_INTERVAL="5"
  ATW_CFG_STATUS_SHOW_GIT="true"
  ATW_CFG_STATUS_SHOW_WORKSPACE_ID="true"

  # Keybinding defaults (tmux prefix + key)
  ATW_CFG_KEYS_ENABLED="true"
  ATW_CFG_RESPECT_EXISTING_KEYS="true"
  ATW_CFG_KEY_AGENT="a"
  ATW_CFG_KEY_FILES="f"
  ATW_CFG_KEY_GIT="g"
  ATW_CFG_KEY_EDITOR="e"
  ATW_CFG_KEY_SHELL="s"
  ATW_CFG_KEY_NEW_AGENT="n"
  ATW_CFG_KEY_HELP="?"
  ATW_CFG_KEY_DETACH="d"
  ATW_CFG_KEY_STOP="Q"

  # Mouse defaults (session-scoped `mouse on` + status/border mouse bindings)
  ATW_CFG_MOUSE_ENABLED="true"
  ATW_CFG_MOUSE_SHORTCUTS="true"

  # Parse config.toml if it exists
  if [ -f "$ATW_CONFIG_FILE" ]; then
    atw_config_parse_file "$ATW_CONFIG_FILE"
  fi

  # Re-apply explicit environment overrides
  [ -n "$_env_tmux" ]    && ATW_CFG_BIN_TMUX="$_env_tmux"
  [ -n "$_env_agy" ]     && ATW_CFG_BIN_AGY="$_env_agy"
  [ -n "$_env_yazi" ]    && ATW_CFG_BIN_YAZI="$_env_yazi"
  [ -n "$_env_lazygit" ] && ATW_CFG_BIN_LAZYGIT="$_env_lazygit"
  [ -n "$_env_nvim" ]    && ATW_CFG_BIN_NVIM="$_env_nvim"
  [ -n "$_env_fzf" ]     && ATW_CFG_BIN_FZF="$_env_fzf"
  [ -n "$_env_rg" ]      && ATW_CFG_BIN_RG="$_env_rg"
  [ -n "$_env_shell" ]   && ATW_CFG_SHELL="$_env_shell"
  [ -n "$_env_root" ]    && ATW_CFG_PROJECT_ROOT="$_env_root"

  # Clamp pane percentages to safe bounds so panes are never tiny or invalid
  ATW_CFG_FILES_WIDTH_PCT="$(atw_config_clamp_int "$ATW_CFG_FILES_WIDTH_PCT" 15 45 25)"
  ATW_CFG_GIT_HEIGHT_PCT="$(atw_config_clamp_int "$ATW_CFG_GIT_HEIGHT_PCT" 15 50 30)"
  ATW_CFG_STATUS_INTERVAL="$(atw_config_clamp_int "$ATW_CFG_STATUS_INTERVAL" 1 60 5)"
}

atw_config_clamp_int() {
  local val="$1" min="$2" max="$3" fallback="$4"
  case "$val" in
    ''|*[!0-9]*) printf '%s\n' "$fallback"; return 0 ;;
  esac
  if [ "$val" -lt "$min" ]; then
    printf '%s\n' "$min"
  elif [ "$val" -gt "$max" ]; then
    printf '%s\n' "$max"
  else
    printf '%s\n' "$val"
  fi
}

# Strip inline comments outside quotes and surrounding quotes from a TOML scalar value
atw_config_clean_value() {
  local raw="$1"
  raw="$(atw_trim "$raw")"
  case "$raw" in
    \"*\")
      # Extract double-quoted content up to closing quote
      raw="${raw#\"}"
      raw="${raw%%\"*}"
      ;;
    \'*\')
      raw="${raw#\'}"
      raw="${raw%%\'*}"
      ;;
    *)
      # Unquoted value: strip trailing # comment
      raw="${raw%%#*}"
      raw="$(atw_trim "$raw")"
      ;;
  esac
  printf '%s' "$raw"
}

# Parse simple section/key=value TOML subset portably in pure Bash
atw_config_parse_file() {
  local file="$1"
  local section=""
  local line key val
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    line="$(atw_trim "$line")"
    case "$line" in
      ""|\#*) continue ;;
      \[*\])
        section="${line#\[}"
        section="${section%%\]*}"
        section="$(atw_tolower "$(atw_trim "$section")")"
        continue
        ;;
    esac
    case "$line" in
      *=*)
        key="$(atw_tolower "$(atw_trim "${line%%=*}")")"
        val="$(atw_config_clean_value "${line#*=}")"
        atw_config_apply_kv "$section" "$key" "$val"
        ;;
    esac
  done < "$file"
}

atw_config_apply_kv() {
  local section="$1" key="$2" val="$3"
  case "${section}.${key}" in
    workspace.project_root|.project_root)   ATW_CFG_PROJECT_ROOT="$(atw_expand_tilde "$val")" ;;
    workspace.shell|.shell)                 ATW_CFG_SHELL="$(atw_expand_tilde "$val")" ;;
    workspace.editor|.editor)               ATW_CFG_EDITOR="$(atw_expand_tilde "$val")" ;;
    workspace.theme|theme.name|.theme)      ATW_CFG_THEME="$val" ;;

    layout.files_width_percent)             ATW_CFG_FILES_WIDTH_PCT="$val" ;;
    layout.git_height_percent)              ATW_CFG_GIT_HEIGHT_PCT="$val" ;;
    layout.min_columns)                     ATW_CFG_MIN_COLS="$val" ;;
    layout.min_lines)                       ATW_CFG_MIN_LINES="$val" ;;

    paths.tmux)                             ATW_CFG_BIN_TMUX="$(atw_expand_tilde "$val")" ;;
    paths.agy)                              ATW_CFG_BIN_AGY="$(atw_expand_tilde "$val")" ;;
    paths.yazi)                             ATW_CFG_BIN_YAZI="$(atw_expand_tilde "$val")" ;;
    paths.lazygit)                          ATW_CFG_BIN_LAZYGIT="$(atw_expand_tilde "$val")" ;;
    paths.nvim)                             ATW_CFG_BIN_NVIM="$(atw_expand_tilde "$val")" ;;
    paths.fzf)                              ATW_CFG_BIN_FZF="$(atw_expand_tilde "$val")" ;;
    paths.rg)                               ATW_CFG_BIN_RG="$(atw_expand_tilde "$val")" ;;

    agent.default_agent)                    ATW_CFG_AGY_DEFAULT_AGENT="$val" ;;
    agent.default_model)                    ATW_CFG_AGY_DEFAULT_MODEL="$val" ;;
    agent.extra_args)                       ATW_CFG_AGY_EXTRA_ARGS="$val" ;;

    status.enabled)                         ATW_CFG_STATUS_ENABLED="$val" ;;
    status.interval_seconds)                ATW_CFG_STATUS_INTERVAL="$val" ;;
    status.show_git)                        ATW_CFG_STATUS_SHOW_GIT="$val" ;;
    status.show_workspace_id)               ATW_CFG_STATUS_SHOW_WORKSPACE_ID="$val" ;;

    keybindings.enabled)                    ATW_CFG_KEYS_ENABLED="$val" ;;
    keybindings.respect_existing)           ATW_CFG_RESPECT_EXISTING_KEYS="$val" ;;
    keybindings.focus_agent)                ATW_CFG_KEY_AGENT="$val" ;;
    keybindings.focus_files)                ATW_CFG_KEY_FILES="$val" ;;
    keybindings.focus_git)                  ATW_CFG_KEY_GIT="$val" ;;
    keybindings.focus_editor)               ATW_CFG_KEY_EDITOR="$val" ;;
    keybindings.focus_shell)                ATW_CFG_KEY_SHELL="$val" ;;
    keybindings.new_agent)                  ATW_CFG_KEY_NEW_AGENT="$val" ;;
    keybindings.help)                       ATW_CFG_KEY_HELP="$val" ;;
    keybindings.detach)                     ATW_CFG_KEY_DETACH="$val" ;;
    keybindings.stop_session)               ATW_CFG_KEY_STOP="$val" ;;

    mouse.enabled|workspace.mouse)          ATW_CFG_MOUSE_ENABLED="$val" ;;
    mouse.shortcuts)                        ATW_CFG_MOUSE_SHORTCUTS="$val" ;;
  esac
}

# Resolve preferred editor binary (nvim -> configured editor -> $EDITOR -> vim -> vi)
atw_resolve_editor() {
  if [ -n "${ATW_CFG_EDITOR:-}" ] && command -v "$ATW_CFG_EDITOR" >/dev/null 2>&1; then
    printf '%s\n' "$ATW_CFG_EDITOR"
  elif command -v "$ATW_CFG_BIN_NVIM" >/dev/null 2>&1; then
    command -v "$ATW_CFG_BIN_NVIM"
  elif [ -n "${EDITOR:-}" ] && command -v "$EDITOR" >/dev/null 2>&1; then
    command -v "$EDITOR"
  elif command -v vim >/dev/null 2>&1; then
    command -v vim
  elif command -v vi >/dev/null 2>&1; then
    command -v vi
  else
    return 1
  fi
}
