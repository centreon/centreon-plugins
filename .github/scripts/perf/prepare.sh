#!/usr/bin/env bash
set -euo pipefail

# Builds the targets measured by run.sh, without modifying the repository:
#   rust-glibc     rust plugin, default target, release profile
#   rust-musl      rust plugin, static musl target (what ships)
#   perl-fatpack   fatpacked Linux SNMP perl plugin, as the packaging job builds
#                  it (fatpack-plugins.pl edits src/ in place, so it runs on a
#                  copy of the sources)
# The rust builds keep line tables, so that callgrind_annotate can name the
# functions.
#
# Usage: prepare.sh
# Environment:
#   REPO_DIR            sources to build (default: this repository)
#   WORK_DIR            where the targets are built (default: REPO_DIR/perf-work)
#   COMMIT              name of the sources, when they are not a git checkout
#   FALLBACK_TOOLCHAIN  toolchain for sources without rust-toolchain.toml
# Prerequisites: cargo with the x86_64-unknown-linux-musl target, perl with
# App::FatPacker, File::Copy::Recursive and JSON.

SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
REPO_DIR="${REPO_DIR:-$(cd "${SCRIPT_DIR}/../../.." && pwd)}"
WORK_DIR="${WORK_DIR:-${REPO_DIR}/perf-work}"
PERL_PACKAGE='centreon-plugin-Operatingsystems-Linux-Snmp'

echo '==> rust-glibc, rust-musl'
(
  cd "${REPO_DIR}/rust-plugins"
  # Older commits do not version Cargo.lock: cargo then resolves the
  # dependencies as of today, not as they were when the commit was made
  locked='--locked'
  if [[ ! -f Cargo.lock ]]; then
    echo 'WARNING: no Cargo.lock, building with the dependency versions of today' >&2
    locked=''
  fi
  # Older commits do not pin their toolchain either: the compiler moves the
  # measurements, so they are built with the one given here rather than with
  # whatever the default toolchain of the machine is
  if [[ ! -f rust-toolchain.toml && -n "${FALLBACK_TOOLCHAIN:-}" ]]; then
    export RUSTUP_TOOLCHAIN="${FALLBACK_TOOLCHAIN}"
  fi
  mkdir -p "${WORK_DIR}/target"
  rustc --version > "${WORK_DIR}/target/rustc-version.txt"
  for target in '' x86_64-unknown-linux-musl; do
    CARGO_TARGET_DIR="${WORK_DIR}/target" CARGO_PROFILE_RELEASE_DEBUG=line-tables-only \
      cargo build ${locked} --release --quiet ${target:+--target "${target}"}
  done
)

echo '==> perl-fatpack'
fatpack_dir="${WORK_DIR}/fatpack-src"
rm -rf "${fatpack_dir}"
mkdir -p "${fatpack_dir}/.github/scripts"
cp -r "${REPO_DIR}/src" "${REPO_DIR}/packaging" "${fatpack_dir}/"
cp "${REPO_DIR}/.github/scripts/fatpack-plugins.pl" "${fatpack_dir}/.github/scripts/"
commit="${COMMIT:-$(git -C "${REPO_DIR}" log -1 --pretty=format:%h)}"
(
  cd "${fatpack_dir}"
  perl .github/scripts/fatpack-plugins.pl "${PERL_PACKAGE}" "perf (${commit})"
)
ls -l "${fatpack_dir}/build/${PERL_PACKAGE}/"
