#!/usr/bin/env bash
# Common portable utilities for Antigravity Terminal Workspace (ATW).
# Compatible with macOS (Bash 3.2+, BSD userland) and Linux (GNU userland).

if [ -n "${ATW_COMMON_LOADED:-}" ]; then
  return 0
fi
ATW_COMMON_LOADED=1

ATW_VERSION="0.1.0"

# Colors (disabled when NO_COLOR is set or stdout is not a tty unless forced)
if [ -z "${NO_COLOR:-}" ] && { [ -t 1 ] || [ "${ATW_FORCE_COLOR:-0}" = "1" ]; }; then
  ATW_C_RESET=$'\033[0m'
  ATW_C_BOLD=$'\033[1m'
  ATW_C_DIM=$'\033[2m'
  ATW_C_GREEN=$'\033[32m'
  ATW_C_YELLOW=$'\033[33m'
  ATW_C_RED=$'\033[31m'
  ATW_C_BLUE=$'\033[34m'
  ATW_C_CYAN=$'\033[36m'
else
  ATW_C_RESET=""
  ATW_C_BOLD=""
  ATW_C_DIM=""
  ATW_C_GREEN=""
  ATW_C_YELLOW=""
  ATW_C_RED=""
  ATW_C_BLUE=""
  ATW_C_CYAN=""
fi

atw_info() {
  printf '%s[atw]%s %s\n' "${ATW_C_BLUE}" "${ATW_C_RESET}" "$*"
}

atw_ok() {
  printf '%s[ok]%s  %s\n' "${ATW_C_GREEN}" "${ATW_C_RESET}" "$*"
}

atw_warn() {
  printf '%s[warn]%s %s\n' "${ATW_C_YELLOW}" "${ATW_C_RESET}" "$*" >&2
}

atw_err() {
  printf '%s[err]%s %s\n' "${ATW_C_RED}" "${ATW_C_RESET}" "$*" >&2
}

atw_die() {
  atw_err "$*"
  exit 1
}

# Detect host OS family: "macos", "linux", or "other"
atw_os() {
  local sys
  sys="$(uname -s 2>/dev/null || echo unknown)"
  case "$sys" in
    Darwin*) echo "macos" ;;
    Linux*)  echo "linux" ;;
    *)       echo "other" ;;
  esac
}

# Lowercase string portably (Bash 3.2 safe)
atw_tolower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

# Trim leading and trailing whitespace
atw_trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# Expand leading ~/ to $HOME/
atw_expand_tilde() {
  local p="$1"
  case "$p" in
    "~")   printf '%s\n' "${HOME}" ;;
    "~/"*) printf '%s/%s\n' "${HOME%/}" "${p#\~/}" ;;
    *)     printf '%s\n' "$p" ;;
  esac
}

# Canonicalize an existing directory path (handles spaces & symlinks on macOS/Linux)
atw_canonical_dir() {
  local target="${1:-.}"
  target="$(atw_expand_tilde "$target")"
  if [ ! -d "$target" ]; then
    return 1
  fi
  (cd -- "$target" 2>/dev/null && pwd -P)
}

# Canonicalize a file path (parent directory must exist)
atw_canonical_file() {
  local target="$1"
  target="$(atw_expand_tilde "$target")"
  local dir base
  dir="$(dirname -- "$target")"
  base="$(basename -- "$target")"
  local canon_dir
  canon_dir="$(atw_canonical_dir "$dir")" || return 1
  printf '%s/%s\n' "${canon_dir%/}" "$base"
}

# Generate a stable 8-character lowercase hex digest from an input string
atw_short_hash() {
  local input="$1"
  local digest=""
  if command -v sha256sum >/dev/null 2>&1; then
    digest="$(printf '%s' "$input" | sha256sum | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    digest="$(printf '%s' "$input" | shasum -a 256 | awk '{print $1}')"
  elif command -v openssl >/dev/null 2>&1; then
    digest="$(printf '%s' "$input" | openssl dgst -sha256 | awk '{print $NF}')"
  else
    digest="$(printf '%s' "$input" | cksum | awk '{printf "%08x", $1}')"
  fi
  printf '%s\n' "${digest:0:8}"
}

# Sanitize a string for safe tmux session names (no '.', ':', slashes, or spaces)
atw_sanitize_name() {
  local raw="$1"
  local clean
  clean="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g; s/--*/-/g; s/^-//; s/-$//')"
  if [ -z "$clean" ]; then
    clean="project"
  fi
  # Truncate basename portion to keep session names readable
  printf '%s\n' "${clean:0:28}"
}

# Derive deterministic, collision-resistant tmux session name for a canonical project path
atw_session_name_for_path() {
  local canon_path="$1"
  local base slug hash
  base="$(basename -- "$canon_path")"
  slug="$(atw_sanitize_name "$base")"
  hash="$(atw_short_hash "$canon_path")"
  printf 'atw-%s-%s\n' "$slug" "$hash"
}

# Derive short workspace ID (8-char hash) for status display
atw_workspace_id_for_path() {
  atw_short_hash "$1"
}

# Runtime directory for per-user sockets/state (mode 0700)
atw_runtime_dir() {
  local uid
  uid="$(id -u 2>/dev/null || echo 0)"
  local base="${ATW_RUNTIME_DIR:-${TMPDIR:-/tmp}/atw-${uid}}"
  if [ ! -d "$base" ]; then
    mkdir -p "$base" 2>/dev/null || true
    chmod 700 "$base" 2>/dev/null || true
  fi
  printf '%s\n' "$base"
}

# Escape a string for safe single-quoted shell execution inside tmux pane startup
atw_shell_quote() {
  local s="$1"
  printf "'%s'" "$(printf '%s' "$s" | sed "s/'/'\\\\''/g")"
}

# Interactive confirmation prompt (returns 0 on yes, 1 on no)
atw_confirm() {
  local prompt="${1:-Are you sure?}"
  if [ "${ATW_ASSUME_YES:-0}" = "1" ]; then
    return 0
  fi
  if [ ! -t 0 ]; then
    atw_err "Confirmation required in non-interactive mode (pass --yes to confirm): ${prompt}"
    return 1
  fi
  local reply=""
  printf '%s [y/N]: ' "$prompt" >&2
  IFS= read -r reply || return 1
  case "$reply" in
    [yY]|[yY][eE][sS]) return 0 ;;
    *) return 1 ;;
  esac
}
