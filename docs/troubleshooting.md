# Troubleshooting

## 1. `atw: command not found` after running `./install.sh`

By default, `./install.sh` places the `atw` launcher symlink in `~/.local/bin/atw`. Ensure `~/.local/bin` is on your `PATH`:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

Add that line to `~/.zshrc` (macOS) or `~/.bashrc` (Linux), then reload your shell.

## 2. `Required dependency 'tmux' (or 'agy') is not installed`

Run `atw doctor` to see exact missing binaries and OS-specific install commands. If a tool is installed outside your default `PATH` (for example `/opt/homebrew/bin/tmux` or `~/.cargo/bin/yazi`), either add that directory to `PATH` or set its explicit path under `[paths]` in `~/.config/atw/config.toml`.

## 3. Opening files in Yazi starts a nested editor instead of switching to the `editor` window

ATW uses Neovim's `--listen` / `--server` remote socket to open files in the existing `editor` window without simulated keystrokes:
1. Check `atw doctor` to confirm `nvim` is installed and `Neovim remote socket (--listen/--server) : supported`.
2. Ensure the Neovim instance inside the `editor` window has not been closed (if exited, restart `nvim --listen "$(atw_runtime_dir)/<session>.nvim.sock"` or reopen the workspace).
3. If you customized `~/.config/yazi/yazi.toml`, make sure your `edit` opener invokes `${EDITOR}` so `EDITOR="atw editor-open"` is respected.

## 4. `Prefix + f` or `Prefix + s` still runs my custom `tmux` binding

When `respect_existing = true` (the default in `config.toml`), ATW scans `~/.tmux.conf` and `~/.config/tmux/tmux.conf` and skips overriding keys you bound yourself. Either:
- Map that action to another key in `~/.config/atw/config.toml` under `[keybindings]`, or
- Set `respect_existing = false` in `~/.config/atw/config.toml` (non-ATW `tmux` sessions will still keep stock behavior via `@atw_managed` session gating).

## 5. Primary `agy` pane was closed accidentally

Run:

```bash
atw agent
```

Inside or outside `tmux`, `atw agent` detects if the workspace has no live `@atw_role=agent` pane and cleanly spawns a fresh primary `agy` pane in the project root without disturbing your `editor`, `shell`, or uncommitted Git changes.
