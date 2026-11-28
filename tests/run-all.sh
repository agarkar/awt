#!/usr/bin/env bash
# Master test runner for Antigravity Terminal Workspace (ATW).

set -euo pipefail

TESTS_DIR="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -P "${TESTS_DIR}/.." && pwd)"

printf '=== 1. Bash Syntax Validation (bash -n) ===\n'
for script in \
  "${ROOT_DIR}/bin/atw" \
  "${ROOT_DIR}/install.sh" \
  "${ROOT_DIR}/uninstall.sh" \
  "${ROOT_DIR}/lib/"*.sh \
  "${TESTS_DIR}/"*.sh; do
  bash -n "$script"
  printf '  [OK] %s\n' "${script#"${ROOT_DIR}/"}"
done

printf '\n=== 2. Automated Test Suites ===\n'
suite_failures=0
for suite in \
  "${TESTS_DIR}/test-launcher.sh" \
  "${TESTS_DIR}/test-sessions.sh" \
  "${TESTS_DIR}/test-config.sh" \
  "${TESTS_DIR}/test-install.sh" \
  "${TESTS_DIR}/test-real-tmux.sh"; do
  if ! bash "$suite"; then
    suite_failures=$((suite_failures + 1))
  fi
done

printf '\n=== Final Result ===\n'
if [ "$suite_failures" -eq 0 ]; then
  printf 'All ATW syntax checks and automated test suites PASSED.\n'
  exit 0
else
  printf '%d test suite(s) reported failures.\n' "$suite_failures" >&2
  exit 1
fi
