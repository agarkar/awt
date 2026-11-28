# Keyboard Shortcuts Reference

## 1. ATW `tmux` Workspace Shortcuts

All ATW shortcuts use your configured `tmux` **Prefix** key (`Ctrl+b` by default unless changed in your `~/.tmux.conf`). Bindings are scoped to ATW-managed sessions (`@atw_managed=1`) and automatically skip keys you have custom-bound in `~/.tmux.conf` when `respect_existing = true`.

| Key | Default Action | Custom Config Key (`[keybindings]`) |
|---|---|---|
| `Prefix + a` | Focus primary Antigravity CLI (`agy`) pane | `focus_agent` |
| `Prefix + f` | Focus Yazi file explorer pane | `focus_files` |
| `Prefix + g` | Focus Lazygit diff & history pane | `focus_git` |
| `Prefix + e` | Switch to full-screen Neovim (`editor`) window | `focus_editor` |
| `Prefix + s` | Switch to build/test (`shell`) window | `focus_shell` |
| `Prefix + n` | Open an additional `agy` agent window | `new_agent` |
| `Prefix + ?` | Show ATW keyboard shortcut popup / summary | `help` |
| `Prefix + d` | Detach client (workspace keeps running) | `detach` |
| `Prefix + Q` | Stop current ATW workspace (interactive `y/n` confirmation) | `stop_session` |

Standard `tmux` window/pane navigation (`Prefix + 0..9`, `Prefix + w`, `Prefix + z` to zoom/unzoom a pane full-screen) also works normally.

---

## 1b. ATW Mouse Controls

Session-scoped mouse mode (`[mouse] enabled = true`) is enabled automatically for ATW sessions while leaving non-ATW `tmux` sessions unchanged:

| Mouse Action | Behavior |
|---|---|
| Left-click `[⤢]` / `[⤡]` icon (status bar far-right) | Fullscreen expand active pane (`[⤢]`) and click again (`[⤡]`) to restore split panes |
| Left-click any pane | Focus pane and pass click into `agy`, `yazi`, `lazygit`, or `nvim` |
| Drag pane border | Resize split panes |
| Double-click pane border | Zoom / unzoom active pane (`resize-pane -Z`) |
| Left-click window name on status bar | Switch window (`workspace`, `editor`, `shell`) |
| Mouse wheel inside pane | Scroll TUI or enter `tmux` scrollback (`copy-mode -e`) in shell panes |
| Mouse wheel on status bar | Switch previous / next window |
| Left-click or right-click `[ATW <project>]` left badge | Open interactive ATW Workspace Menu (`display-menu`) |
| Middle-click `[ATW <project>]` left badge | Jump directly to primary Antigravity (`agy`) pane |
| Left-click right status (`git:<branch>`) | Focus Lazygit review pane |

---

## 2. Antigravity CLI (`agy`) Interactive Keys & Slash Commands

Used directly inside an active `agy` pane:

| Input | Action |
|---|---|
| `/` | Open interactive slash-command autocomplete |
| `/help` | View `agy` help, commands, and shortcuts |
| `/agents` | Inspect subagents, background tasks, and pending subagent requests |
| `/resume` | Open interactive conversation picker |
| `/model` | Switch active model |
| `/config` | Open CLI settings |
| `/quit` or `Ctrl+D Ctrl+D` | Exit `agy` (pane drops cleanly into your shell) |

---

## 3. Yazi File Explorer Shortcuts

When using ATW's default Yazi configuration (`~/.config/atw/yazi/`):

| Key | Action |
|---|---|
| `j` / `k` | Move down / up |
| `h` / `l` | Parent directory / enter directory or open file |
| `e` or `Enter` | Open selected file in ATW's `editor` Neovim window |
| `.` | Toggle hidden dotfiles |
| `Y` or `c p` | Copy full file path |
| `/` or `f` | Filter / find files in directory |
| `Z` / `z` | Jump with `fzf` / `zoxide` (when installed) |

---

## 4. Lazygit Review Shortcuts

Inside the Lazygit pane (`Prefix + g` or `atw diff`):

| Key | Action |
|---|---|
| `1`–`5` | Jump between Status, Files, Branches, Commits, Stash panels |
| `Enter` | Drill into file hunks / individual lines |
| `Space` | Stage / unstage selected file or hunk |
| `c` | Commit staged changes |
| `d` | View discard menu (manual confirmation inside Lazygit) |
| `?` | Open Lazygit keybinding menu |
