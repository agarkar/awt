#!/usr/bin/env bash
# Automated tests for reversible installer (`install.sh`) and uninstaller (`uninstall.sh`).

set -euo pipefail
# shellcheck source=test_helper.sh
source "$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

printf '=== Running test-install.sh ===\n'

setup_test_sandbox

# Seed existing user dotfiles to verify installer & uninstaller never touch them
printf 'set -g mouse on\n' > "${HOME}/.tmux.conf"
mkdir -p "${XDG_CONFIG_HOME}/yazi"
printf '# user yazi\n' > "${XDG_CONFIG_HOME}/yazi/yazi.toml"
tmux_sum_before="$(file_checksum "${HOME}/.tmux.conf")"
yazi_sum_before="$(file_checksum "${XDG_CONFIG_HOME}/yazi/yazi.toml")"

PREFIX_DIR="${HOME}/.local"

# 1. Standard copy install
bash "${ATW_REPO_ROOT}/install.sh" --prefix "$PREFIX_DIR" --config-dir "$ATW_CONFIG_DIR" >/dev/null

assert_file_exists "${PREFIX_DIR}/bin/atw" "install.sh creates ~/.local/bin/atw symlink"
assert_file_exists "${PREFIX_DIR}/share/atw/bin/atw" "install.sh installs runtime copy in share/atw"
assert_file_exists "${ATW_CONFIG_DIR}/config.toml" "install.sh seeds ~/.config/atw/config.toml"
assert_file_exists "${ATW_CONFIG_DIR}/tmux.conf" "install.sh seeds ~/.config/atw/tmux.conf"
assert_file_exists "${ATW_CONFIG_DIR}/yazi/yazi.toml" "install.sh seeds ~/.config/atw/yazi/yazi.toml"

ver_out="$("${PREFIX_DIR}/bin/atw" --version)"
assert_contains "$ver_out" "atw 0.1.0" "installed ~/.local/bin/atw executes cleanly"

# 2. Re-running install.sh preserves user edits in ~/.config/atw/config.toml
printf '\n# custom user comment\n' >> "${ATW_CONFIG_DIR}/config.toml"
cfg_sum_custom="$(file_checksum "${ATW_CONFIG_DIR}/config.toml")"
bash "${ATW_REPO_ROOT}/install.sh" --prefix "$PREFIX_DIR" --config-dir "$ATW_CONFIG_DIR" >/dev/null
assert_eq "$cfg_sum_custom" "$(file_checksum "${ATW_CONFIG_DIR}/config.toml")" "re-install preserves customized ~/.config/atw/config.toml"

# 3. Default uninstall removes binary & runtime dir while preserving ~/.config/atw
bash "${ATW_REPO_ROOT}/uninstall.sh" --prefix "$PREFIX_DIR" --config-dir "$ATW_CONFIG_DIR" >/dev/null
assert_file_missing "${PREFIX_DIR}/bin/atw" "uninstall.sh removes ~/.local/bin/atw"
assert_file_missing "${PREFIX_DIR}/share/atw" "uninstall.sh removes ~/.local/share/atw"
assert_file_exists "${ATW_CONFIG_DIR}/config.toml" "default uninstall preserves ~/.config/atw/config.toml"

# 4. Link-mode install + full `--purge-config --yes` uninstall
bash "${ATW_REPO_ROOT}/install.sh" --prefix "$PREFIX_DIR" --config-dir "$ATW_CONFIG_DIR" --link >/dev/null
assert_file_exists "${PREFIX_DIR}/bin/atw" "install.sh --link creates launcher symlink"
bash "${ATW_REPO_ROOT}/uninstall.sh" --prefix "$PREFIX_DIR" --config-dir "$ATW_CONFIG_DIR" --purge-config --yes >/dev/null
assert_file_missing "${PREFIX_DIR}/bin/atw" "uninstall removes linked launcher"
assert_file_missing "$ATW_CONFIG_DIR" "uninstall --purge-config --yes removes ~/.config/atw"

# 5. User dotfiles untouched throughout install/uninstall cycle
assert_eq "$tmux_sum_before" "$(file_checksum "${HOME}/.tmux.conf")" "install/uninstall never modified ~/.tmux.conf"
assert_eq "$yazi_sum_before" "$(file_checksum "${XDG_CONFIG_HOME}/yazi/yazi.toml")" "install/uninstall never modified ~/.config/yazi/yazi.toml"

teardown_test_sandbox
exit "$TEST_FAIL_COUNT"
