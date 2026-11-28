#!/usr/bin/env bash
# Reversible uninstaller for Antigravity Terminal Workspace (ATW).
# Preserves active tmux sessions, user dotfiles, and ~/.config/atw unless --purge-config is passed.

set -euo pipefail

PREFIX="${ATW_PREFIX:-${HOME}/.local}"
BIN_DIR=""
DATA_DIR=""
CONFIG_DIR="${ATW_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/atw}"
PURGE_CONFIG=0
ASSUME_YES=0

usage() {
  cat <<EOF
Usage: ./uninstall.sh [options]

Options:
  --prefix <dir>       Install prefix used during install (default: ~/.local)
  --bin-dir <dir>      Binary symlink directory (default: <prefix>/bin)
  --data-dir <dir>     ATW runtime files directory (default: <prefix>/share/atw)
  --config-dir <dir>   ATW config directory (default: ~/.config/atw)
  --purge-config       Also remove ~/.config/atw (prompts unless --yes is passed)
  -y, --yes            Skip interactive confirmation for --purge-config
  -h, --help           Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)       shift; PREFIX="$1" ;;
    --bin-dir)      shift; BIN_DIR="$1" ;;
    --data-dir)     shift; DATA_DIR="$1" ;;
    --config-dir)   shift; CONFIG_DIR="$1" ;;
    --purge-config) PURGE_CONFIG=1 ;;
    -y|--yes)       ASSUME_YES=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)              printf '[err] Unknown option: %s\n' "$1" >&2; exit 1 ;;
  esac
  shift
done

# Read install receipt if available and explicit overrides were not supplied
if [ -f "${CONFIG_DIR}/.install-receipt" ]; then
  # shellcheck disable=SC1090
  while IFS='=' read -r k v; do
    case "$k" in
      BIN_PATH) [ -n "$BIN_DIR" ]  || BIN_DIR="$(dirname -- "$v")" ;;
      DATA_DIR) [ -n "$DATA_DIR" ] || DATA_DIR="$v" ;;
    esac
  done < "${CONFIG_DIR}/.install-receipt"
fi

BIN_DIR="${BIN_DIR:-${PREFIX}/bin}"
DATA_DIR="${DATA_DIR:-${PREFIX}/share/atw}"

if [ -L "${BIN_DIR}/atw" ] || [ -f "${BIN_DIR}/atw" ]; then
  rm -f "${BIN_DIR}/atw"
  printf '[ok]  Removed %s/atw\n' "$BIN_DIR"
else
  printf '[atw] Launcher %s/atw not present (skipped)\n' "$BIN_DIR"
fi

if [ -d "$DATA_DIR" ]; then
  rm -rf "$DATA_DIR"
  printf '[ok]  Removed runtime directory %s\n' "$DATA_DIR"
fi

rm -f "${CONFIG_DIR}/.install-receipt" 2>/dev/null || true

if [ "$PURGE_CONFIG" -eq 1 ] && [ -d "$CONFIG_DIR" ]; then
  do_purge=0
  if [ "$ASSUME_YES" -eq 1 ]; then
    do_purge=1
  elif [ -t 0 ]; then
    printf 'Remove ATW configuration directory %s? [y/N]: ' "$CONFIG_DIR" >&2
    IFS= read -r ans || ans=""
    case "$ans" in [yY]|[yY][eE][sS]) do_purge=1 ;; esac
  else
    printf '[err] Pass --yes with --purge-config in non-interactive shells.\n' >&2
    exit 1
  fi

  if [ "$do_purge" -eq 1 ]; then
    rm -rf "$CONFIG_DIR"
    printf '[ok]  Removed configuration directory %s\n' "$CONFIG_DIR"
  else
    printf '[atw] Kept configuration directory %s\n' "$CONFIG_DIR"
  fi
elif [ -d "$CONFIG_DIR" ]; then
  printf '[atw] Preserved configuration in %s (pass --purge-config to remove)\n' "$CONFIG_DIR"
fi

printf '[ok]  ATW uninstall complete. Existing tmux sessions and user dotfiles were untouched.\n'
