# Antigravity CLI & Environment Compatibility Report

## 1. Inspected Baseline Environment

Discovery commands were executed against the local environment before designing any Antigravity-specific integrations:

| Component / Binary | Status on Inspected Host | Version / Path | Role in ATW |
|---|---|---|---|
| OS / Kernel | Verified | Linux `6.1.0-18-amd64` (Debian) | Target: macOS first, Linux supported |
| `bash` | Installed | GNU Bash `5.2.15` (`/bin/bash`) | Portable scripts compatible with macOS Bash 3.2+ and Linux Bash 4/5+ |
| `agy` | Installed | `1.5.19` (`~/.local/bin/agy`) | Primary AI coding agent & approval authority |
| `git` | Installed | `2.39.5` (`/usr/bin/git`) | Git branch/status checks & repo inspection |
| `tmux` | Missing on build host | — | Required at runtime for workspace sessions/panes |
| `yazi` | Missing on build host | — | Optional/recommended file explorer pane (graceful shell fallback) |
| `lazygit` | Missing on build host | — | Optional/recommended Git TUI pane (graceful `git status`/shell fallback) |
| `nvim` | Missing on build host (`vim`/`vi` installed) | — | Recommended editor (`--listen`/`--server` remote open; falls back to `$EDITOR`/`vim`/`vi`) |
| `fzf` | Missing on build host | — | Optional fuzzy picker for session/conversation selection |
| `rg` | Missing on build host | — | Optional fast repo search companion |

Existing user configuration files (`~/.tmux.conf`, `~/.config/tmux`, `~/.config/yazi`, `~/.config/nvim`, `~/.config/atw`, `~/.gemini/antigravity-cli/settings.json`) were checked and left untouched.

---

## 2. Verified `agy` (`v1.5.19`) Public CLI Capabilities

Inspected via `agy --help`, `agy --version`, and `agy help <subcommand>`.

### 2.1 Supported Top-Level Flags

| Flag | Verified Behavior | ATW Usage |
|---|---|---|
| `(no args)` | Starts an interactive Antigravity CLI TUI session in the current working directory | Default command in the primary `workspace` agent pane |
| `-c`, `--continue` | Continues the most recent saved conversation in the TUI | Used by `atw resume` when no conversation ID is passed |
| `-r <id>`, `--resume <id>`, `--conversation <id>` | Resumes a specific saved conversation by ID | Used by `atw resume <id>` |
| `--agent <name>` | Selects a named agent definition for the session | Optional user pass-through (`agent_default` config or CLI args) |
| `--model <name>` | Selects model for the CLI session | Optional user pass-through (`model_default` config) |
| `--mode <accept-edits\|auto\|plan>` | Sets session execution mode | Never forced to bypass approvals; optional user config only |
| `--add-dir <dir>` | Adds extra workspace directory (repeatable) | Optional pass-through |
| `--project <id\|name>` / `--new-project` | Associates session with a project | Optional pass-through |
| `-i`, `--prompt-interactive` | Runs an initial prompt interactively and stays in TUI | Available to users; not used to inject synthetic commands |
| `-p`, `--print` | Non-interactive single-prompt print mode (`--output-format text\|json\|stream-json`) | Not used for workspace interactive panes |
| `--dangerously-skip-permissions` | Skips tool permission prompts | **Explicitly prohibited by ATW** — ATW never passes this flag |

### 2.2 Supported Public Subcommands

| Subcommand | Verified Behavior | Machine-Readable? | ATW Usage |
|---|---|---|---|
| `agy conversations list [--limit N] [--sort size\|age]` | Prints saved conversations and disk usage | No (`--json` not supported; plain text output) | Displayed by `atw agents --conversations` / `atw resume --list` for user reference |
| `agy conversations clean` | Deletes old/specific saved conversations | Interactive/CLI | Never invoked automatically by ATW |
| `agy agents` / `agy agent` | Lists configured agent *definitions* (requires writable `~/.gemini/antigravity-cli`) | No (plain text; lists agent types, **not** running sessions) | Informational only; not confused with live running agent sessions |
| `agy models` | Lists available models | No | Informational only |
| `agy remote-control <start\|status\|stop>` | Manages remote-control background daemon | Plain text | Left under direct user control |
| `agy mcp`, `agy plugin` | Manages MCP servers and plugins | Plain text | Left under direct user control |
| `agy acp` | Starts Agent Client Protocol stdio server | JSON-RPC stdio (IDE integration protocol) | Not used in V1 (ATW uses native interactive `agy` TUI, not a custom TUI/ACP client) |

### 2.3 Interactive TUI Slash Commands vs. CLI Commands

Official Antigravity CLI documentation confirms the following commands exist **only interactively inside the running `agy` TUI** (typed by the user at the `agy` prompt), **not** as external shell subcommands:

- `/agents` — Opens the interactive subagent/background task manager inside `agy`.
- `/resume` — Opens the interactive past-conversation picker inside `agy`.
- `/config` (or `/settings`) — Opens user preferences inside `agy`.
- `/model`, `/usage`, `/statusline`, `/rewind`, `/help`, `/quit`.
- `/tasks` and `/diff` — **Not** verified as `agy` CLI flags or subcommands in `v1.5.19`.

ATW **never** injects slash commands into an active `agy` pane via `tmux send-keys`, avoiding brittle keystroke injection and accidental input corruption while an agent or approval prompt is active.

---

## 3. Unverified / Unavailable Interfaces & Fallback Matrix

Per the ATW architecture principle, private storage directories (`~/.gemini/antigravity-cli/conversations`, `brain/`, `daemon/`) are **never** parsed or reverse-engineered, and terminal panes are **never** scraped.

| Capability | Public `agy` External API Exists? | ATW Verified Implementation / Fallback |
|---|---|---|
| Primary agent session | Yes (`agy` in project directory) | Dedicated upper-right pane (`@atw_role=agent`) in `workspace` window |
| Resume conversation | Yes (`agy --continue`, `agy --resume <id>`) | `atw resume [id]` launches/focuses an agent pane/window using `--continue` or `--resume <id>` without killing active agents |
| Navigate multiple active agents | No external `agy` live-session daemon API | Tracked via tmux pane/window metadata (`@atw_role=agent`); `atw agents` lists live tmux agent panes/windows (with `fzf` picker when available) and optionally runs `agy conversations list --sort age` |
| Pending approval count / state | **No** external machine-readable API | `atw approvals` focuses the active `agy` pane (or lets the user select among live `agy` windows) where native interactive prompts appear; never fabricates counts or auto-approves |
| Live model / token / execution status in tmux bar | **No** external machine-readable API | Status bar shows verified workspace metadata only: project name, Git branch, dirty file count, active window, workspace ID, and live tmux agent pane count |
| Git diff review (`atw diff`) | Not an `agy` CLI subcommand | Focuses the workspace's `lazygit` pane (or runs `git diff`/`git status` view if `lazygit` is absent) |
| Opening files from Yazi in existing Neovim | Supported by Neovim (`nvim --listen <sock>` / `nvim --server <sock> --remote <file>`) | `atw editor-open <file>` connects to the workspace Neovim socket and focuses the `editor` window; falls back to opening `$EDITOR`/`nvim`/`vim` directly |
