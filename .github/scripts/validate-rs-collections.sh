#!/usr/bin/env bash
# Validates Rust SNMP collections against the format version each one declares.
#
# Usage: validate-rs-collections.sh [collection file...]
#
# Without arguments, every collection under rust-plugins/rs-collections is checked.
# Run from the root of the repository. Exits non-zero as soon as one collection is
# rejected, after having reported them all.
#
# A collection is never validated against the newest schema, only against the one its
# "format_version" names, so an older format keeps being enforced as it was written.
#
# Each collection is then given to the plugin itself with --check-format, which finds
# what a schema cannot express (undefined macros, identifiers designating several
# elements, ...). Its warnings fail the validation as much as its errors. The plugin
# is the one named by RS_SNMP_PLUGIN, or else the one built here from rust-plugins
# with cargo.
#
# Under GitHub Actions the problems are reported as annotations, and a missing
# check-jsonschema or cargo is an error rather than a skipped check.

set -euo pipefail

collections_dir="rust-plugins/rs-collections"
schema_dir="rust-plugins/schema"
crate_dir="rust-plugins"

# exit code, raised by problem()
status=0

on_github_actions() {
  [[ "${GITHUB_ACTIONS:-}" == "true" ]]
}

problem() {
  local file="$1"
  local message="$2"

  if on_github_actions ; then
    echo "::error file=${file}::${message}"
  else
    echo "${file}: ${message}" >&2
  fi
  status=1
}

check_collection() {
  local file="$1"
  local format_version schema expected_ref declared_ref

  format_version="$(jq -r '.format_version // ""' "${file}" 2>/dev/null)"
  if [[ -z "${format_version}" ]] ; then
    problem "${file}" 'declares no "format_version", the plugin will refuse it'
    return
  fi

  schema="${schema_dir}/v${format_version}/rs-collection.schema.json"
  if [[ ! -f "${schema}" ]] ; then
    problem "${file}" "declares the format version ${format_version}, but ${schema} does not exist"
    return
  fi

  # the "$schema" key is what an editor follows, so it has to be the published URL of
  # the very version the plugin will enforce. Taken from that schema's own $id rather
  # than spelled out here, so there is one place where the URL is written down.
  expected_ref="$(jq -r '."$id" // ""' "${schema}" 2>/dev/null)"
  if [[ -z "${expected_ref}" ]] ; then
    problem "${schema}" 'declares no "$id", collections cannot reference it'
    return
  fi

  declared_ref="$(jq -r '."$schema" // ""' "${file}" 2>/dev/null)"
  if [[ "${declared_ref}" != "${expected_ref}" ]] ; then
    problem "${file}" "declares \"\$schema\": \"${declared_ref}\", expected \"${expected_ref}\""
  fi

  if [[ -n "${check_jsonschema}" ]] ; then
    if ! output="$("${check_jsonschema}" --schemafile "${schema}" "${file}" 2>&1)" ; then
      problem "${file}" "does not comply with ${schema}"
      echo "${output}" >&2
    fi
  fi

  check_with_plugin "${file}"
}

# --check-format exits with the monitoring statuses: 0 valid, 1 valid with warnings,
# 2 invalid, 3 not checked
check_with_plugin() {
  local file="$1"
  local output rc

  if [[ -z "${plugin}" ]] ; then
    return
  fi

  rc=0
  output="$("${plugin}" --json "${file}" --check-format 2>&1)" || rc=$?
  case "${rc}" in
    0) return ;;
    1) problem "${file}" "is accepted by the plugin with warnings, fix them" ;;
    2) problem "${file}" "is rejected by the plugin" ;;
    *) problem "${file}" "could not be checked by the plugin (exit status ${rc})" ;;
  esac
  echo "${output}" >&2
}

# Sets 'plugin' to the plugin checking the collections, building it when needed.
locate_plugin() {
  if [[ -n "${RS_SNMP_PLUGIN:-}" ]] ; then
    plugin="${RS_SNMP_PLUGIN}"
    [[ -x "${plugin}" ]] || { echo "RS_SNMP_PLUGIN='${plugin}' is not an executable" >&2 ; exit 1 ; }
    return
  fi

  if ! type -p cargo > /dev/null ; then
    if on_github_actions ; then
      echo "::error::could not locate cargo, build the plugin or set RS_SNMP_PLUGIN before validating collections"
      exit 1
    fi
    echo "could not locate cargo, the collections are not checked by the plugin" >&2
    plugin=''
    return
  fi

  # from the crate, so that rustup selects the toolchain pinned in its rust-toolchain.toml,
  # and --locked, so that the build never rewrites Cargo.lock behind the committer's back
  if ! ( cd "${crate_dir}" && cargo build --quiet --release --locked ) >&2 ; then
    echo "could not build the plugin of ${crate_dir}, the collections cannot be checked" >&2
    exit 1
  fi
  plugin="${crate_dir}/target/release/centreon-plugin-rust-snmp"
}

type -p jq > /dev/null || { echo "could not locate jq" >&2 ; exit 1 ; }

check_jsonschema="$(type -p check-jsonschema || true)"
if [[ -z "${check_jsonschema}" ]] ; then
  if on_github_actions ; then
    echo "::error::could not locate check-jsonschema, install it before validating collections"
    exit 1
  fi
  echo "could not locate check-jsonschema, the collections are not checked against their schema" >&2
fi

locate_plugin

if (( $# > 0 )) ; then
  collections=("$@")
else
  mapfile -t collections < <(find "${collections_dir}" -type f -name '*.json' | sort)
  if (( ${#collections[@]} == 0 )) ; then
    echo "no collection found under ${collections_dir}" >&2
    exit 1
  fi
  echo "Validating ${#collections[@]} collection(s) against the format version each declares"
fi

for collection in "${collections[@]}" ; do
  check_collection "${collection}"
done

exit "${status}"
