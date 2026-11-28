#!/usr/bin/env bash
# Reversible user-space installer for Antigravity Terminal Workspace (ATW).
# - Never installs system packages or alters global dotfiles (~/.tmux.conf, ~/.bashrc, Neovim, Yazi, Antigravity)
# - Seeds ~/.config/atw/ only where files do not already exist

set -euo pipefail

SRC_DIR="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

PREFIX="${ATW_PREFIX:-${HOME}/.local}"
BIN_DIR=""
DATA_DIR=""
CONFIG_DIR="${ATW_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/atw}"
LINK_MODE=0
FORCE_CONFIG=0

usage() {
  cat <<EOF
Usage: ./install.sh [options]

Options:
  --prefix <dir>       Install prefix (default: ~/.local)
  --bin-dir <dir>      Binary symlink directory (default: <prefix>/bin)
  --data-dir <dir>     ATW runtime files directory (default: <prefix>/share/atw)
  --config-dir <dir>   ATW config directory (default: ~/.config/atw)
  --link               Symlink directly to this checkout instead of copying runtime files
  --force-config       Overwrite default files inside ~/.config/atw (never touches ~/.tmux.conf)
  -h, --help           Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)       shift; PREFIX="$1" ;;
    --bin-dir)      shift; BIN_DIR="$1" ;;
    --data-dir)     shift; DATA_DIR="$1" ;;
    --config-dir)   shift; CONFIG_DIR="$1" ;;
    --link)         LINK_MODE=1 ;;
    --force-config) FORCE_CONFIG=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)              printf '[err] Unknown option: %s\n' "$1" >&2; exit 1 ;;
  esac
  shift
done

BIN_DIR="${BIN_DIR:-${PREFIX}/bin}"
DATA_DIR="${DATA_DIR:-${PREFIX}/share/atw}"

mkdir -p "$BIN_DIR"
mkdir -p "${CONFIG_DIR}/yazi" "${CONFIG_DIR}/themes"

if [ "$LINK_MODE" -eq 1 ]; then
  TARGET_ATW="${SRC_DIR}/bin/atw"
else
  mkdir -p "${DATA_DIR}/bin" "${DATA_DIR}/lib" "${DATA_DIR}/config/yazi" "${DATA_DIR}/config/themes"
  cp "${SRC_DIR}/bin/atw" "${DATA_DIR}/bin/atw"
  chmod +x "${DATA_DIR}/bin/atw"
  cp "${SRC_DIR}/lib/"*.sh "${DATA_DIR}/lib/"
  cp "${SRC_DIR}/config/config.toml" "${DATA_DIR}/config/config.toml"
  cp "${SRC_DIR}/config/tmux.conf" "${DATA_DIR}/config/tmux.conf"
  cp "${SRC_DIR}/config/yazi/"*.toml "${DATA_DIR}/config/yazi/"
  cp "${SRC_DIR}/config/themes/"*.conf "${DATA_DIR}/config/themes/"
  TARGET_ATW="${DATA_DIR}/bin/atw"
fi

ln -sf "$TARGET_ATW" "${BIN_DIR}/atw"

# Seed ~/.config/atw defaults without overwriting existing user customizations
seed_file() {
  local src="$1"
  local dst="$2"
  if [ ! -e "$dst" ] || [ "$FORCE_CONFIG" -eq 1 ]; then
    cp "$src" "$dst"
    printf '[ok]  Installed config: %s\n' "$dst"
  else
    printf '[atw] Preserved existing config: %s\n' "$dst"
  fi
}

seed_file "${SRC_DIR}/config/config.toml"          "${CONFIG_DIR}/config.toml"
seed_file "${SRC_DIR}/config/tmux.conf"            "${CONFIG_DIR}/tmux.conf"
seed_file "${SRC_DIR}/config/yazi/yazi.toml"       "${CONFIG_DIR}/yazi/yazi.toml"
seed_file "${SRC_DIR}/config/yazi/keymap.toml"     "${CONFIG_DIR}/yazi/keymap.toml"
seed_file "${SRC_DIR}/config/themes/default.conf"  "${CONFIG_DIR}/themes/default.conf"

# Migrate v0.1.0 invalid `"$schema" = ...` TOML key and legacy Yazi `<26.x` `"$@"`-only opener in seeded configs
for _yf in "${CONFIG_DIR}/yazi/yazi.toml" "${CONFIG_DIR}/yazi/keymap.toml"; do
  if [ -f "$_yf" ] && grep -q '^"\$schema"[[:space:]]*=' "$_yf" 2>/dev/null; then
    grep -v '^"\$schema"[[:space:]]*=' "$_yf" > "${_yf}.tmp" && mv "${_yf}.tmp" "$_yf"
    printf '[ok]  Migrated invalid $schema key in %s\n' "$_yf"
  fi
done
if [ -f "${CONFIG_DIR}/yazi/yazi.toml" ] && grep -Fq 'run = '\''${EDITOR:-nvim} "$@"'\''' "${CONFIG_DIR}/yazi/yazi.toml" 2>/dev/null; then
  cp "${SRC_DIR}/config/yazi/yazi.toml" "${CONFIG_DIR}/yazi/yazi.toml"
  printf '[ok]  Migrated Yazi 26.x file opener placeholder in %s\n' "${CONFIG_DIR}/yazi/yazi.toml"
fi

cat > "${CONFIG_DIR}/.install-receipt" <<EOF
BIN_PATH=${BIN_DIR}/atw
DATA_DIR=${DATA_DIR}
CONFIG_DIR=${CONFIG_DIR}
LINK_MODE=${LINK_MODE}
EOF

printf '[ok]  Installed atw launcher -> %s/atw\n' "$BIN_DIR"
case ":${PATH}:" in
  *":${BIN_DIR}:"*) ;;
  *)
    printf '[atw] Note: %s is not currently on your PATH.\n' "$BIN_DIR"
    printf '      Add this line to your shell profile if needed:\n'
    printf '        export PATH="%s:$PATH"\n' "$BIN_DIR"
    ;;
esac
printf '[atw] Run "%s/atw doctor" to verify your environment.\n' "$BIN_DIR"
