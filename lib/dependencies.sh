#!/usr/bin/env bash
# Dependency checker and `atw doctor` diagnostics for ATW.

if [ -n "${ATW_DEPENDENCIES_LOADED:-}" ]; then
  return 0
fi
ATW_DEPENDENCIES_LOADED=1

# Check whether a binary is available on PATH or as an executable path
atw_has_cmd() {
  local bin="$1"
  command -v "$bin" >/dev/null 2>&1
}

# Extract single-line version summary for a tool without hanging
atw_tool_version() {
  local bin="$1"
  if ! atw_has_cmd "$bin"; then
    printf 'not installed'
    return 1
  fi
  local raw="" out=""
  if raw="$("$bin" --version 2>&1)"; then
    out="$(printf '%s\n' "$raw" | head -n 1 | tr -d '\r')"
  elif raw="$("$bin" -V 2>&1)"; then
    out="$(printf '%s\n' "$raw" | head -n 1 | tr -d '\r')"
  fi
  printf '%s' "${out:-unknown}"
}

# Verify what flags the installed `agy` binary actually exposes in `--help`
atw_verify_agy_capabilities() {
  ATW_AGY_AVAILABLE=0
  ATW_AGY_SUPPORTS_CONTINUE=0
  ATW_AGY_SUPPORTS_RESUME=0
  ATW_AGY_SUPPORTS_CONVERSATIONS=0
  ATW_AGY_SUPPORTS_AGENT_FLAG=0
  ATW_AGY_SUPPORTS_MODEL_FLAG=0

  if ! atw_has_cmd "$ATW_CFG_BIN_AGY"; then
    return 1
  fi
  ATW_AGY_AVAILABLE=1

  local help_out=""
  help_out="$("$ATW_CFG_BIN_AGY" --help 2>&1 || true)"

  case "$help_out" in *--continue*)      ATW_AGY_SUPPORTS_CONTINUE=1 ;; esac
  case "$help_out" in *--resume*|*--conversation*) ATW_AGY_SUPPORTS_RESUME=1 ;; esac
  case "$help_out" in *conversations*)   ATW_AGY_SUPPORTS_CONVERSATIONS=1 ;; esac
  case "$help_out" in *--agent*)         ATW_AGY_SUPPORTS_AGENT_FLAG=1 ;; esac
  case "$help_out" in *--model*)         ATW_AGY_SUPPORTS_MODEL_FLAG=1 ;; esac
  return 0
}

# Check whether installed `nvim` supports `--listen` / `--server` remote control
atw_nvim_supports_remote() {
  if ! atw_has_cmd "$ATW_CFG_BIN_NVIM"; then
    return 1
  fi
  local help_out=""
  help_out="$("$ATW_CFG_BIN_NVIM" --help 2>&1 || true)"
  case "$help_out" in
    *--listen*--server*|*--server*--listen*) return 0 ;;
    *--listen*) return 0 ;;
    *) return 1 ;;
  esac
}

# Print OS-specific install hint without installing anything automatically
atw_install_hint() {
  local pkg="$1"
  local os
  os="$(atw_os)"
  case "${os}:${pkg}" in
    macos:agy|linux:agy)   printf 'See https://antigravity.google/docs/getting-started' ;;
    macos:tmux)            printf 'brew install tmux' ;;
    macos:yazi)            printf 'brew install yazi' ;;
    macos:lazygit)         printf 'brew install lazygit' ;;
    macos:nvim)            printf 'brew install neovim' ;;
    macos:fzf)             printf 'brew install fzf' ;;
    macos:rg)              printf 'brew install ripgrep' ;;
    macos:git)             printf 'xcode-select --install  # or: brew install git' ;;
    linux:tmux)            printf 'sudo apt install tmux  # or distro package manager' ;;
    linux:yazi)            printf 'cargo install --locked yazi-fm yazi-cli  # or package manager' ;;
    linux:lazygit)         printf 'Install lazygit from distro packages or GitHub releases' ;;
    linux:nvim)            printf 'sudo apt install neovim  # or distro package manager' ;;
    linux:fzf)             printf 'sudo apt install fzf  # or distro package manager' ;;
    linux:rg)              printf 'sudo apt install ripgrep  # or distro package manager' ;;
    linux:git)             printf 'sudo apt install git' ;;
    *)                     printf 'Install %s and ensure it is on PATH' "$pkg" ;;
  esac
}

# Guard required runtime dependencies before launching or attaching a workspace
atw_require_workspace_deps() {
  local missing_required=0
  if ! atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    atw_err "Required dependency 'tmux' (${ATW_CFG_BIN_TMUX}) is not installed."
    atw_err "  Install hint: $(atw_install_hint tmux)"
    missing_required=1
  fi
  if ! atw_has_cmd "$ATW_CFG_BIN_AGY"; then
    atw_err "Required dependency 'agy' (${ATW_CFG_BIN_AGY}) is not installed."
    atw_err "  Install hint: $(atw_install_hint agy)"
    missing_required=1
  fi
  if [ "$missing_required" -ne 0 ]; then
    atw_err "Run 'atw doctor' for a complete environment report."
    return 1
  fi
  return 0
}

# Require only tmux (used for `atw list`, `atw stop`, `atw attach`)
atw_require_tmux() {
  if ! atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    atw_err "Required dependency 'tmux' (${ATW_CFG_BIN_TMUX}) is not installed."
    atw_err "  Install hint: $(atw_install_hint tmux)"
    return 1
  fi
  return 0
}

#Format one doctor check line
atw_doctor_row() {
  local tier="$1" label="$2" bin="$3" key="$4"
  if atw_has_cmd "$bin"; then
    local path ver
    path="$(command -v "$bin")"
    ver="$(atw_tool_version "$bin")"
    printf '  %s[OK]%s   %-10s %-10s %s (%s)\n' \
      "${ATW_C_GREEN}" "${ATW_C_RESET}" "$label" "[$tier]" "$ver" "$path"
    return 0
  else
    local color="${ATW_C_YELLOW}"
    local tag="[WARN]"
    if [ "$tier" = "required" ]; then
      color="${ATW_C_RED}"
      tag="[MISS]"
    fi
    printf '  %s%-6s%s %-10s %-10s missing — %s\n' \
      "$color" "$tag" "${ATW_C_RESET}" "$label" "[$tier]" "$(atw_install_hint "$key")"
    return 1
  fi
}

# Full `atw doctor` command
# Exits 0 if required dependencies (`tmux`, `agy`) are present; 1 if any required dependency is missing.
# Pass `--strict` to also fail when recommended tools (`yazi`, `lazygit`, `nvim`, `fzf`, `rg`, `git`) are missing.
atw_cmd_doctor() {
  local strict=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --strict) strict=1 ;;
      -h|--help)
        printf 'Usage: atw doctor [--strict]\n'
        return 0
        ;;
      *)
        atw_die "Unknown option for 'atw doctor': $1"
        ;;
    esac
    shift
  done

  local req_failures=0
  local rec_failures=0

  printf '%sAntigravity Terminal Workspace (atw v%s) — Doctor%s\n\n' \
    "${ATW_C_BOLD}" "${ATW_VERSION}" "${ATW_C_RESET}"

  printf '%sEnvironment:%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  printf '  OS            : %s (%s)\n' "$(atw_os)" "$(uname -sr 2>/dev/null || echo unknown)"
  printf '  Shell         : %s (running Bash %s)\n' "${ATW_CFG_SHELL}" "${BASH_VERSION:-unknown}"
  printf '  Inside tmux   : %s\n' "$([ -n "${TMUX:-}" ] && echo "yes" || echo "no")"
  printf '  ATW config    : %s (%s)\n\n' "${ATW_CONFIG_FILE}" "$([ -f "${ATW_CONFIG_FILE}" ] && echo "loaded" || echo "using defaults")"

  printf '%sCore Dependencies:%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  atw_doctor_row "required" "agy"     "$ATW_CFG_BIN_AGY"     "agy"     || req_failures=$((req_failures + 1))
  atw_doctor_row "required" "tmux"    "$ATW_CFG_BIN_TMUX"    "tmux"    || req_failures=$((req_failures + 1))
  atw_doctor_row "recommended" "git"  "git"                  "git"     || rec_failures=$((rec_failures + 1))

  printf '\n%sWorkspace Tools (graceful fallback if absent):%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  atw_doctor_row "recommended" "yazi"    "$ATW_CFG_BIN_YAZI"    "yazi"    || rec_failures=$((rec_failures + 1))
  atw_doctor_row "recommended" "lazygit" "$ATW_CFG_BIN_LAZYGIT" "lazygit" || rec_failures=$((rec_failures + 1))
  atw_doctor_row "recommended" "nvim"    "$ATW_CFG_BIN_NVIM"    "nvim"    || rec_failures=$((rec_failures + 1))
  atw_doctor_row "optional"    "fzf"     "$ATW_CFG_BIN_FZF"     "fzf"     || rec_failures=$((rec_failures + 1))
  atw_doctor_row "optional"    "rg"      "$ATW_CFG_BIN_RG"      "rg"      || rec_failures=$((rec_failures + 1))

  local fallback_editor=""
  if fallback_editor="$(atw_resolve_editor)"; then
    printf '  %s[INFO]%s Active editor fallback chain resolved to: %s\n' \
      "${ATW_C_CYAN}" "${ATW_C_RESET}" "$fallback_editor"
  fi
  if atw_nvim_supports_remote; then
    printf '  %s[INFO]%s Neovim remote socket (--listen/--server) : supported\n' \
      "${ATW_C_CYAN}" "${ATW_C_RESET}"
  else
    printf '  %s[INFO]%s Neovim remote socket (--listen/--server) : unavailable (will open new editor instance)\n' \
      "${ATW_C_CYAN}" "${ATW_C_RESET}"
  fi

  printf '\n%sVerified Antigravity CLI Capabilities:%s\n' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  if atw_verify_agy_capabilities; then
    printf '  --continue (resume latest)       : %s\n' "$([ "$ATW_AGY_SUPPORTS_CONTINUE" -eq 1 ] && echo "supported" || echo "not detected")"
    printf '  --resume / --conversation <id>   : %s\n' "$([ "$ATW_AGY_SUPPORTS_RESUME" -eq 1 ] && echo "supported" || echo "not detected")"
    printf '  conversations list subcommand    : %s\n' "$([ "$ATW_AGY_SUPPORTS_CONVERSATIONS" -eq 1 ] && echo "supported" || echo "not detected")"
    printf '  --agent / --model flags          : %s\n' "$([ "$ATW_AGY_SUPPORTS_AGENT_FLAG" -eq 1 ] && echo "supported" || echo "not detected")"
    printf '  External live-approval status API: not exposed by agy CLI (using native TUI focus fallback)\n'
  else
    printf '  Skipped capability probe because agy was not found.\n'
  fi

  printf '\n%sSummary:%s ' "${ATW_C_BOLD}" "${ATW_C_RESET}"
  if [ "$req_failures" -eq 0 ] && [ "$rec_failures" -eq 0 ]; then
    printf '%sAll required and recommended tools are installed. Ready to run `atw open .`.%s\n' \
      "${ATW_C_GREEN}" "${ATW_C_RESET}"
    return 0
  elif [ "$req_failures" -eq 0 ]; then
    printf '%sCore runtime ready (%d optional/recommended tool(s) missing; fallbacks enabled).%s\n' \
      "${ATW_C_YELLOW}" "$rec_failures" "${ATW_C_RESET}"
    [ "$strict" -eq 1 ] && return 1 || return 0
  else
    printf '%s%d required dependency/dependencies missing (%d recommended also missing).%s\n' \
      "${ATW_C_RED}" "$req_failures" "$rec_failures" "${ATW_C_RESET}"
    return 1
  fi
}
