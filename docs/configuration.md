# Configuration Guide

ATW stores all of its configuration under `~/.config/atw/` (or `$XDG_CONFIG_HOME/atw/`):

```text
~/.config/atw/
├── config.toml          # Layout, paths, status bar, and keybinding settings
├── tmux.conf            # Optional tmux commands sourced when opening a workspace
├── yazi/
│   ├── yazi.toml        # Yazi preferences (used only if ~/.config/yazi does not exist)
│   └── keymap.toml      # Yazi shortcut additions
└── themes/
    └── default.conf     # Session status-bar color variables
```

Existing `~/.tmux.conf`, `~/.config/nvim/`, `~/.config/yazi/`, and `~/.gemini/antigravity-cli/settings.json` files are **never modified**.

## `config.toml` Reference

### `[workspace]`
- `project_root` (string, default `"~"`): Default base project directory.
- `shell` (string, default `$SHELL`): Shell executable for the `shell` window and pane fallbacks.
- `editor` (string, default `""`): Explicit editor binary override; when empty, resolves `nvim` -> `$EDITOR` -> `vim` -> `vi`.
- `theme` (string, default `"default"`): Loads `~/.config/atw/themes/<theme>.conf`.

### `[layout]`
- `files_width_percent` (integer `15..45`, default `25`): Width percentage of the left Yazi pane.
- `git_height_percent` (integer `15..50`, default `30`): Height percentage of the lower-right Lazygit pane.
- `min_columns` (integer, default `100`): Minimum terminal width for the 3-pane split before switching to compact multi-window mode.
- `min_lines` (integer, default `26`): Minimum terminal height for the 3-pane split.

### `[paths]`
Custom executable names or full paths for `tmux`, `agy`, `yazi`, `lazygit`, `nvim`, `fzf`, and `rg`.

### `[agent]`
- `default_agent` (string): Passed to `agy --agent <name>` if non-empty.
- `default_model` (string): Passed to `agy --model <name>` if non-empty.
- `extra_args` (string): Extra public flags appended to `agy`. Note that `--dangerously-skip-permissions` is rejected to preserve interactive approval safety.

### `[status]`
- `enabled` (bool, default `true`): Enable ATW session-scoped tmux status bar.
- `interval_seconds` (integer `1..60`, default `5`): Refresh interval in seconds.
- `show_git` (bool, default `true`): Show Git branch and changed-file count.
- `show_workspace_id` (bool, default `true`): Show 8-character workspace ID in left status badge.

### `[keybindings]`
- `enabled` (bool, default `true`): Register ATW prefix shortcuts.
- `respect_existing` (bool, default `true`): Skip binding any key explicitly bound in `~/.tmux.conf` or `~/.config/tmux/tmux.conf`.
- `focus_agent`, `focus_files`, `focus_git`, `focus_editor`, `focus_shell`, `new_agent`, `help`, `detach`, `stop_session`: Single-key bindings under your `tmux` Prefix.

### `[mouse]`
- `enabled` (bool, default `true`): Enables session-scoped `tmux` mouse support (`mouse on`) for ATW workspaces without changing global `tmux` mouse settings.
- `shortcuts` (bool, default `true`): Registers ATW status-bar and pane-border mouse bindings (`MouseDown1StatusLeft` menu, `MouseDown2StatusLeft` focus agent, `MouseDown1StatusRight` focus Git, `DoubleClick1Border` toggle zoom), skipping any mouse event already customized in `~/.tmux.conf` when `respect_existing = true`.

## Environment Variable Overrides

Environment variables take precedence over `config.toml`:
- `ATW_CONFIG_DIR`, `ATW_CONFIG_FILE`
- `ATW_BIN_TMUX`, `ATW_BIN_AGY`, `ATW_BIN_YAZI`, `ATW_BIN_LAZYGIT`, `ATW_BIN_NVIM`, `ATW_BIN_FZF`, `ATW_BIN_RG`
- `ATW_SHELL`
- `ATW_RUNTIME_DIR`
