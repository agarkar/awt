# Architecture

## Overview

Antigravity Terminal Workspace (`atw`) is a modular Bash orchestration layer around `tmux` and `agy`. Rather than re-implementing terminal rendering, file previews, Git staging, or agent approval workflows in a custom TUI, `atw` composes best-in-class terminal tools and coordinates them with `tmux` pane/session metadata.

## Module Layout

```text
bin/atw                 CLI entry point & subcommand router
lib/
├── common.sh           OS detection, path canonicalization, SHA-256 session hashing, confirmations
├── config.sh           Pure-Bash TOML parser for ~/.config/atw/config.toml + env overrides
├── dependencies.sh     Tool discovery, version probing, `agy --help` capability verification, `atw doctor`
├── sessions.sh         Session discovery (`@atw_managed`), exact-target attach/switch, safe `stop`
├── workspace.sh        3-window layout builder, compact-terminal adaptation, Neovim socket opener, prefix bindings
├── agent.sh            Primary/secondary `agy` pane management, `atw agents`, `atw resume`, `atw approvals`
├── git.sh              Lock-free (`--no-optional-locks`) Git queries and `atw diff` navigation
└── status.sh           Session-scoped tmux status bar renderer (`status-render`)
```

## Key Design Decisions

### 1. Deterministic, Collision-Resistant Session Identity
Every target project path is canonicalized via `(cd -- "$target" && pwd -P)` (resolving symlinks and preserving spaces) and hashed to an 8-character digest:
- Session name: `atw-<sanitized-basename>-<8char-hash>`
- Two repositories sharing the same folder name (e.g., `~/work/client-a/api` and `~/work/client-b/api`) produce distinct hashes and never collide.
- Dots (`.`) and colons (`:`) are stripped from session names so `tmux` target specifications (`=session:window.pane`) remain unambiguous.

### 2. Pane Role Tagging (`@atw_role`)
Every pane created by ATW is tagged with a pane-scoped `tmux` option (`@atw_role` = `files` | `agent` | `git` | `editor` | `shell`, plus `@atw_primary_agent=1` on the primary agent pane). Navigation (`atw focus-pane`, `atw diff`, `atw agent`, `atw approvals`) resolves panes dynamically by `@atw_role` rather than brittle hard-coded pane indices (`0.1`), so navigation continues to work even if panes are rearranged or compact layout mode splits panes across windows.

### 3. Non-Invasive `tmux` & Yazi Integration
- **Status bar** options are set with `tmux set-option -t "=${session}" ...` so non-ATW `tmux` sessions on the same server keep the user's untouched status bar.
- **Prefix bindings** check `~/.tmux.conf` / `~/.config/tmux/tmux.conf` for user conflicts first, and wrap actions in `if-shell -F '#{==:#{@atw_managed},1}'` so stock `tmux` keys (`s`, `f`, `n`, `?`) retain normal behavior in non-ATW sessions.
- **Neovim integration** starts `nvim --listen <runtime-dir>/<session>.nvim.sock` in the `editor` window and sets `EDITOR="atw editor-open"` in the Yazi pane. Opening a file from Yazi calls `nvim --server <sock> --remote <file>` and focuses `editor`—zero simulated keystrokes.

### 4. Strict Agent & Git Safety Boundaries
- ATW blocks `--dangerously-skip-permissions` even if added to `extra_args`.
- ATW never runs `tmux send-keys` into an agent pane and never auto-accepts prompts.
- Git queries in `lib/git.sh` and `lib/status.sh` pass `--no-optional-locks` so background status refreshes never contend with `git` or `lazygit` index locks, and ATW never stages, discards, commits, or pushes code.
