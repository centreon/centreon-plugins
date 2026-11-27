#!/usr/bin/env bash
set -euo pipefail

# Runs the rust-plugins checks that the staged files can affect, so that a commit
# is blocked as early as possible by the same checks as the 'lint' job of
# .github/workflows/generic-plugins.yml. The checks themselves are defined once,
# in rust-plugins/scripts/check.sh:
#   lock    when Cargo.toml or Cargo.lock is staged
#   fmt     when a Rust source file, the rustfmt configuration or the nightly
#           pin of rustfmt-toolchain.txt is staged
#   clippy  when a Rust source file, a lalrpop grammar, Cargo.toml, Cargo.lock,
#           the toolchain pin or the clippy configuration is staged
# The unit tests are left to the CI and to 'scripts/check.sh test'.
#
# The toolchains are optional here, unlike in check.sh: when cargo or the nightly
# rustfmt is missing the hook warns, skips the checks that need it and lets the
# commit through.
#
# Note that cargo reads the files as they stand in the working tree, not as they
# are staged, which is the same approximation as the other pre-commit checks.

# Directory of this script, without forking to dirname
SCRIPT_DIR="${BASH_SOURCE[0]%/*}"
if [[ "${SCRIPT_DIR}" == "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR='.'
fi
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

CRATE_DIR='rust-plugins'

# Select the checks from the staged files, deleted ones included: removing a
# module or a dependency can break the build as much as changing it
RUN_LOCK=false
RUN_FMT=false
RUN_CLIPPY=false
while IFS= read -r file; do
  case "${file}" in
    "${CRATE_DIR}"/*) ;;
    *) continue ;;
  esac
  case "${file#"${CRATE_DIR}"/}" in
    Cargo.toml | Cargo.lock)
      RUN_LOCK=true
      RUN_CLIPPY=true
      ;;
    *.rs)
      RUN_FMT=true
      RUN_CLIPPY=true
      ;;
    rustfmt.toml | .rustfmt.toml | rustfmt-toolchain.txt) RUN_FMT=true ;;
    *.lalrpop | rust-toolchain.toml | clippy.toml) RUN_CLIPPY=true ;;
  esac
done < <(git diff --cached --name-only --diff-filter=ACMRD)

# Nothing to do, stay quiet
if [[ "${RUN_LOCK}" == false && "${RUN_FMT}" == false && "${RUN_CLIPPY}" == false ]]; then
  exit 0
fi

if ! type -p cargo > /dev/null; then
  warning "Could not locate cargo. Skipping the ${CRATE_DIR} checks."
  warning "Install: https://rustup.rs"
  exit 0
fi

if [[ "${RUN_FMT}" == true ]]; then
  NIGHTLY_TOOLCHAIN="$(< "${CRATE_DIR}/rustfmt-toolchain.txt")"
  if ! type -p rustup > /dev/null || ! rustup run "${NIGHTLY_TOOLCHAIN}" rustfmt --version > /dev/null 2>&1; then
    warning "Could not locate rustfmt for ${NIGHTLY_TOOLCHAIN}. Skipping the ${CRATE_DIR} formatting check."
    warning "Install: rustup toolchain install ${NIGHTLY_TOOLCHAIN} --profile minimal --component rustfmt"
    RUN_FMT=false
  fi
fi

CHECKS=()
if [[ "${RUN_LOCK}" == true ]]; then
  CHECKS+=(lock)
fi
if [[ "${RUN_FMT}" == true ]]; then
  CHECKS+=(fmt)
fi
if [[ "${RUN_CLIPPY}" == true ]]; then
  CHECKS+=(clippy)
fi

info "Running the ${CRATE_DIR} checks: ${CHECKS[*]}"
if ! "${CRATE_DIR}/scripts/check.sh" "${CHECKS[@]}"; then
  fatal "The ${CRATE_DIR} checks failed (see above): fix them, stage the result and commit again"
fi
info "The ${CRATE_DIR} checks passed"
