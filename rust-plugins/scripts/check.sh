#!/usr/bin/env bash
set -euo pipefail

# Quality gate of rust-plugins: the single definition of the checks run by the
# pre-commit hook (.githooks/pre-commit.d/10_rust_checks.sh) and by the 'lint'
# and 'build' jobs of .github/workflows/generic-plugins.yml, so that they cannot
# drift apart. Run it before pushing to catch issues without a CI round trip.
#
# Every check runs even when a previous one failed, so that a single run reports
# every issue, and the script exits non-zero when any of them failed. A missing
# toolchain is a failure here: only the pre-commit hook tolerates it.
#
# The cargo commands pass --locked, so that none of them silently rewrites
# Cargo.lock to build something else than what is committed.

usage() {
  cat << 'EOF'
Usage: scripts/check.sh [CHECK...]

Runs the given checks of rust-plugins, in that order, from any directory.

Checks:
  lock    Cargo.lock is consistent with Cargo.toml
  fmt     formatting, on the dated nightly of rustfmt-toolchain.txt
  clippy  clippy with warnings denied, no-panic lints of Cargo.toml included
  test    unit tests, benches included
  all     every check above (default)
EOF
}

# Run from the crate root, wherever the script is called from
SCRIPT_DIR="${BASH_SOURCE[0]%/*}"
if [[ "${SCRIPT_DIR}" == "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR='.'
fi
cd "${SCRIPT_DIR}/.."

ALL_CHECKS=(lock fmt clippy test)

step() {
  echo "==> $*"
}

# Report a failure, as an error annotation of the run in GitHub Actions.
# Usage: fail [--file=<path from the repository root>] <message>
fail() {
  local file=''
  if [[ "${1}" == --file=* ]]; then
    file="${1#--file=}"
    shift
  fi
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    echo "::error${file:+ file=${file}}::$*"
  else
    echo "FAILED: $*"
  fi
}

check_lock() {
  step "Cargo.lock consistency: cargo metadata --locked"
  if ! cargo metadata --locked --format-version 1 > /dev/null; then
    fail --file=rust-plugins/Cargo.lock \
      "Cargo.lock is out of date with Cargo.toml: run 'cargo update --workspace' in rust-plugins and commit Cargo.lock"
    return 1
  fi
}

# rustfmt.toml uses options that are only available on the nightly channel
# (comment_width, wrap_comments, imports_granularity, trailing_comma), which a
# stable rustfmt ignores. Only the formatting runs on nightly, pinned to a date
# so that the result does not change from one run to the next.
check_fmt() {
  local nightly
  nightly="$(< rustfmt-toolchain.txt)"
  step "Formatting: cargo +${nightly} fmt --check"
  if ! rustup run "${nightly}" rustfmt --version > /dev/null 2>&1; then
    fail "rustfmt for ${nightly} is missing: rustup toolchain install ${nightly} --profile minimal --component rustfmt"
    return 1
  fi
  if ! cargo "+${nightly}" fmt --check; then
    fail "rust-plugins is not formatted: run 'cargo +${nightly} fmt' in rust-plugins"
    return 1
  fi
}

check_clippy() {
  step "Lints: cargo clippy --locked --all-targets --release -- -D warnings"
  if ! cargo clippy --locked --all-targets --release --quiet -- -D warnings; then
    fail "clippy reports warnings: fix them, or run 'cargo clippy --fix' in rust-plugins"
    return 1
  fi
}

# --all-targets also builds the benches, which run once in test mode: criterion,
# a bench-only dev-dependency, is otherwise reported as an unused dependency.
check_test() {
  step "Unit tests: cargo test --locked --all-targets"
  if ! cargo test --locked --all-targets --quiet; then
    fail "unit tests failed"
    return 1
  fi
}

if (($# == 0)); then
  set -- all
fi

CHECKS=()
while (($# > 0)); do
  case "${1}" in
    all) CHECKS+=("${ALL_CHECKS[@]}") ;;
    lock | fmt | clippy | test) CHECKS+=("${1}") ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown check: ${1}" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

FAILED=()
for CHECK in "${CHECKS[@]}"; do
  if ! "check_${CHECK}"; then
    FAILED+=("${CHECK}")
  fi
done

if ((${#FAILED[@]} > 0)); then
  echo "CHECKS FAILED: ${FAILED[*]}"
  exit 1
fi
echo "CHECKS PASSED: ${CHECKS[*]}"
