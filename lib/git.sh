#!/usr/bin/env bash
# Read-only Git helpers and `atw diff` Git review navigation.
# Never stages, discards, commits, or pushes changes, and never claims change provenance.

if [ -n "${ATW_GIT_LOADED:-}" ]; then
  return 0
fi
ATW_GIT_LOADED=1

# Check whether a directory is inside a Git working tree (without locking index)
atw_git_is_repo() {
  local dir="$1"
  command -v git >/dev/null 2>&1 || return 1
  git -C "$dir" --no-optional-locks rev-parse --is-inside-work-tree >/dev/null 2>&1
}

# Return current branch name or detached short commit SHA
atw_git_branch() {
  local dir="$1"
  atw_git_is_repo "$dir" || return 1
  local branch=""
  branch="$(git -C "$dir" --no-optional-locks symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  if [ -z "$branch" ]; then
    branch="$(git -C "$dir" --no-optional-locks rev-parse --short HEAD 2>/dev/null || echo "HEAD")"
    branch="@${branch}"
  fi
  printf '%s\n' "$branch"
}

# Return count of changed/untracked working-tree entries (provenance-neutral)
atw_git_changed_count() {
  local dir="$1"
  atw_git_is_repo "$dir" || { printf '0\n'; return 1; }
  local status_out=""
  status_out="$(git -C "$dir" --no-optional-locks status --porcelain=v1 2>/dev/null || true)"
  if [ -z "$status_out" ]; then
    printf '0\n'
  else
    printf '%s\n' "$status_out" | grep -c '^' || printf '0\n'
  fi
}

# `atw diff [session|path] [--open]`
# Focuses the Git review (Lazygit) pane in an active ATW workspace, or shows a read-only
# fallback summary if no workspace is active. Never modifies working tree or index state.
atw_cmd_diff() {
  local query=""
  local open_if_missing=0
  local detach_only=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --open)
        open_if_missing=1
        ;;
      -d|--detach|--no-attach)
        detach_only=1
        ;;
      -h|--help)
        cat <<EOF
Usage: atw diff [session|project-path] [--open]

Focuses the Git review (Lazygit) pane in the project's ATW workspace.
Never stages, discards, commits, or pushes changes automatically.
EOF
        return 0
        ;;
      -*)
        atw_die "Unknown option for 'atw diff': $1"
        ;;
      *)
        query="$1"
        ;;
    esac
    shift
  done

  if atw_has_cmd "$ATW_CFG_BIN_TMUX"; then
    local session=""
    if session="$(atw_resolve_existing_session "$query" 2>/dev/null)"; then
      atw_focus_role_in_session "$session" "git"
      atw_connect_session "$session" "$detach_only"
      return 0
    fi

    if [ "$open_if_missing" -eq 1 ]; then
      local target_dir="${query:-.}"
      local canon=""
      canon="$(atw_canonical_dir "$target_dir")" || atw_die "Directory not found: ${target_dir}"
      atw_require_workspace_deps || exit 1
      session="$(atw_session_name_for_path "$canon")"
      atw_create_workspace_session "$session" "$canon"
      atw_focus_role_in_session "$session" "git"
      atw_connect_session "$session" "$detach_only"
      return 0
    fi
  fi

  # Fallback when no ATW tmux workspace is active: launch Lazygit directly or print read-only summary
  local dir="${query:-.}"
  local canon_dir=""
  canon_dir="$(atw_canonical_dir "$dir")" || atw_die "No active workspace or directory matching '${dir}'."
  if ! atw_git_is_repo "$canon_dir"; then
    atw_die "Directory is not a Git repository: ${canon_dir}"
  fi

  if atw_has_cmd "$ATW_CFG_BIN_LAZYGIT" && [ -t 0 ] && [ "$detach_only" -eq 0 ]; then
    "$ATW_CFG_BIN_LAZYGIT" -p "$canon_dir"
  else
    atw_info "Read-only working tree summary for ${canon_dir}:"
    git -C "$canon_dir" --no-optional-locks status -sb
    git -C "$canon_dir" --no-optional-locks diff --stat
  fi
}
