# Antigravity Terminal Workspace (`atw`)

A keyboard-first, persistent terminal development environment built around **Google Antigravity CLI (`agy`)**, **`tmux`**, **Yazi**, **Lazygit**, and **Neovim**—without a graphical IDE or custom TUI wrapper.

## Core Principles

- **Native Agent & Approval Authority:** `agy` runs interactively in its own pane and remains 100% responsible for tool approvals, planning, and agent execution. ATW never auto-approves, injects synthetic approval keystrokes, or scrapes terminal buffers.
- **Persistent Project Sessions:** Each canonical project path maps to a collision-resistant `tmux` session (`atw-<slug>-<hash>`). Detaching leaves all processes running; re-opening reconnects without spawning duplicate agents.
- **Zero Dotfile Pollution:** ATW keeps its configuration in `~/.config/atw/` and applies session-scoped `tmux` status settings and `@atw_managed`-gated prefix bindings—preserving your existing `~/.tmux.conf`, Neovim, Yazi, and Antigravity configurations.

## Workspace Layout

```text
Window 1: workspace
┌──────────────────┬───────────────────────────────────────────┐
│                  │                                           │
│  Yazi            │  Antigravity CLI (agy)                    │
│  (files, ~25%)   │  (primary interactive agent & approvals)  │
│                  │                                           │
│                  ├───────────────────────────────────────────┤
│                  │  Lazygit (diffs, hunks, history, ~30%)    │
└──────────────────┴───────────────────────────────────────────┘
Window 2: editor   -> Full-screen Neovim (--listen remote socket)
Window 3: shell    -> Dedicated build / test / debug shell
```

On narrow/compact terminals (`<100x26` by default), ATW automatically adapts panes into full-size windows so panes never become unreadably small.

## Quick Start

### 1. Prerequisites

| Tool | Requirement | macOS (Homebrew) | Debian / Ubuntu |
|---|---|---|---|
| `agy` | **Required** | [Antigravity Getting Started](https://antigravity.google/docs/getting-started) | [Antigravity Getting Started](https://antigravity.google/docs/getting-started) |
| `tmux` | **Required** | `brew install tmux` | `sudo apt install tmux` |
| `git` | Recommended | `brew install git` | `sudo apt install git` |
| `yazi` | Recommended | `brew install yazi` | Package manager / `cargo install --locked yazi-fm yazi-cli` |
| `lazygit` | Recommended | `brew install lazygit` | Package manager / GitHub release |
| `nvim` | Recommended | `brew install neovim` | `sudo apt install neovim` |
| `fzf`, `rg` | Optional | `brew install fzf ripgrep` | `sudo apt install fzf ripgrep` |

### 2. Install

```bash
./install.sh
atw doctor
```

### 3. Launch a Workspace

```bash
atw open ~/projects/my-app
# or from inside a repository:
atw
```

## CLI Commands

| Command | Description |
|---|---|
| `atw [path]` / `atw open [path]` | Create or reattach the ATW workspace for `path` (`--detach` to start in background) |
| `atw list` | List active ATW workspaces, IDs, attachment states, and project paths |
| `atw attach [session\|path]` | Attach (outside `tmux`) or switch client (inside `tmux`) to an active workspace |
| `atw stop [session\|path] [--yes]` | Confirm and stop a specific ATW workspace without affecting other sessions |
| `atw diff [path] [--open]` | Focus the Lazygit diff/review pane (read-only fallback if outside `tmux`) |
| `atw agent [path] [--new]` | Focus/start the primary `agy` pane, or open an additional agent window (`--new`) |
| `atw agents [--conversations]` | List live `tmux` agent panes in the workspace + saved `agy` conversations |
| `atw resume [id] [--list]` | Resume latest (`agy --continue`) or specific (`agy --resume <id>`) conversation in a dedicated window |
| `atw approvals [session\|path]` | Focus the active `agy` pane for native interactive approval review |
| `atw doctor [--strict]` | Verify installed binaries and supported `agy` CLI capabilities |
| `atw help [keys]` | Show CLI help or `tmux` keyboard shortcuts |

## Keyboard Navigation

Uses your existing `tmux` Prefix (default `Ctrl+b`), active only inside ATW sessions:

| Shortcut | Action |
|---|---|
| `Prefix + a` | Focus primary Antigravity agent pane |
| `Prefix + f` | Focus Yazi file explorer pane |
| `Prefix + g` | Focus Lazygit Git review pane |
| `Prefix + e` | Switch to full-screen Neovim `editor` window |
| `Prefix + s` | Switch to `shell` window |
| `Prefix + n` | Spawn a new secondary `agy` agent window |
| `Prefix + ?` | Open ATW keyboard shortcut popup |
| `Prefix + d` | Detach from workspace (processes continue running) |
| `Prefix + Q` | Stop current ATW workspace session (interactive `y/n` confirmation) |

## Mouse Navigation

Enabled automatically on ATW sessions (without altering global `tmux` mouse settings on non-ATW sessions):

| Mouse Action | Behavior |
|---|---|
| Left-click `[⤢]` / `[⤡]` icon (status bar right) | Expand active pane fullscreen (`[⤢]`) and click again (`[⤡]`) to restore split view |
| Left-click any pane | Focus pane & forward clicks to Yazi / `agy` / Lazygit / Neovim |
| Drag pane divider | Resize panes interactively |
| Double-click pane divider | Toggle full-screen zoom on active pane |
| Left-click window tab (`0:workspace`, `1:editor`, `2:shell`) | Switch active window |
| Scroll wheel in pane / status bar | Scroll TUI or shell history / cycle windows on status bar |
| Left-click or right-click `[ATW]` status badge | Open interactive **ATW Workspace Menu** |
| Middle-click `[ATW]` status badge | Instant 1-click jump to primary Antigravity (`agy`) pane |
| Left-click right Git status (`git:<branch>`) | Focus Lazygit diff/review pane |

## Documentation

- [Architecture](docs/architecture.md)
- [Compatibility & Verified `agy` Capabilities](docs/compatibility.md)
- [Keyboard Shortcuts](docs/keyboard-shortcuts.md)
- [Configuration Reference](docs/configuration.md)
- [Troubleshooting](docs/troubleshooting.md)

## Testing

```bash
bash tests/run-all.sh
```

## Uninstall

```bash
./uninstall.sh
# Also remove ~/.config/atw:
./uninstall.sh --purge-config
```
