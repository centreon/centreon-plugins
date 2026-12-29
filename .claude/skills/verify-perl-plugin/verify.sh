#!/usr/bin/env bash
# Verify a Perl plugin change: the pre-commit hooks, the review idioms
# (resources/tools/review-idioms.sh) and the Robot tests of the touched
# packages, on what changed since the branch left its base (committed,
# uncommitted, untracked and deleted files).
#
#   .claude/skills/verify-perl-plugin/verify.sh [--base <ref>]
#
#   --base   branch to compare with (default: origin/develop)
#
# Robot runs from src/ with the robot on PATH and is stopped after
# VERIFY_PERL_PLUGIN_TIMEOUT seconds (default 1200).
#
# Result, last line and exit code:
#   RESULT: PASS           0  everything that changed was checked and passed
#   RESULT: FAIL           1  a check failed (first failures printed above)
#   RESULT: NOT VERIFIED   2  nothing to check, setup missing or bad option
#   RESULT: PARTIAL        3  checks passed, but the "Not checked" list is not
#                             empty (no Robot test, Robot not run...)
#
# Tests: .claude/skills/verify-perl-plugin/test-verify.sh
set -uo pipefail

usage() {
  sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
}

not_verified() {
  printf '%s\nRESULT: NOT VERIFIED\n' "$1"
  exit 2
}

base='origin/develop'
while (($# > 0)); do
  case $1 in
    --base)
      (($# >= 2)) || not_verified '--base needs a value.'
      base="$2"
      shift 2
      ;;
    --base=*)
      base="${1#--base=}"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      not_verified "Unknown option: $1 (see --help)."
      ;;
  esac
done

root="$(git rev-parse --show-toplevel 2> /dev/null)" || not_verified 'Not in a git repository.'
# Every path below is relative to the repository root.
cd "${root}" || not_verified "Cannot enter ${root}."
[[ -x .githooks/pre-commit ]] || not_verified 'No executable .githooks/pre-commit: not a centreon-plugins checkout.'
logs="$(mktemp -d "${TMPDIR:-/tmp}/verify-perl-plugin.XXXXXX")" ||
  not_verified 'Cannot create a temporary directory.'

failed=0
gaps=()          # what was not checked, listed before the result
targets=()       # Robot test folders to run
keep_logs=0      # the log directory is kept only when the result is not PASS
max_packages=10  # above, shared code is left to the CI, which tests every user
limit="${VERIFY_PERL_PLUGIN_TIMEOUT:-1200}"

cleanup() {
  ((keep_logs == 1)) || rm -rf "${logs}"
}
trap cleanup EXIT
trap 'cleanup; trap - EXIT; exit 130' INT
trap 'cleanup; trap - EXIT; exit 143' TERM

# Prints the step result and, on failure, the first relevant lines of its log.
report() {
  local status="$1" step="$2" log="${3:-}"
  printf '%-5s %s\n' "${status}" "${step}"
  if [[ "${status}" == 'FAIL' ]]; then
    failed=1
    if [[ -n "${log}" ]]; then
      sed 's/\x1b\[[0-9;]*m//g' "${log}" > "${log}.plain"
      { grep -E 'TIMEOUT|ERROR|FATAL|\| FAIL \||[Ee]rror|line [0-9]+|leaks found' "${log}.plain" || tail -n 25 "${log}.plain"; } |
        head -n 25 | sed 's/^/      /'
    fi
  fi
}

# Prints its arguments once each, sorted, one per line.
unique() {
  (($# > 0)) && printf '%s\n' "$@" | sort -u
}

# Prints the Perl modules a Robot log could not load that do not belong to
# src/ (their first path component is not a src/ folder).
missing_modules() {
  local module
  sed -n "s/.*Can't locate \([^ ]*\.pm\) in @INC.*/\1/p" "$1" | sort -u |
    while IFS= read -r module; do
      [[ -e "src/${module%%/*}" ]] || printf '%s\n' "${module}"
    done
}

# Reports a Robot run, with the environment causes it can recognise.
robot_report() {
  local rc="$1" step="$2" log="$3" missing
  if ((rc == 0)); then
    report PASS "${step}"
    return
  fi
  if ((rc == 124)); then
    printf '\nTIMEOUT after %ss: stopped (snmpsim or Mockoon not answering?). Run it again.\n' "${limit}" >> "${log}"
    report FAIL "${step}: TIMEOUT" "${log}"
    return
  fi
  report FAIL "${step}" "${log}"
  missing="$(missing_modules "${log}" | tr '\n' ' ')"
  if [[ -n "${missing}" ]]; then
    printf '      NOTE the environment lacks Perl modules (%s): install the plugin dependencies, see tests/README.md\n' "${missing% }"
  fi
  if grep -rqs --include='*.snmpwalk' '' "${targets[@]}" && command -v ss > /dev/null 2>&1 &&
    ! ss -lun 2> /dev/null | grep -q ':2024 '; then
    echo '      NOTE nothing listens on UDP 2024: start snmpsim, see tests/README.md'
  fi
}

# Adds the Robot folders of a package, as the CI selects them: tests/<path>
# for each path of its "files", the framework and shared code excepted.
package_tests() {
  local pkg="$1" path found=0
  [[ -n "${seen_packages[${pkg}]:-}" ]] && return
  seen_packages[${pkg}]=1
  while IFS= read -r path; do
    case ${path} in
      centreon* | example* | snmp_standard* | '') continue ;;
    esac
    if [[ -e "tests/${path}" ]]; then
      targets+=("tests/${path%/}")
      found=1
    fi
  done < <(jq -r '.files[]?' "${pkg}" 2> /dev/null)
  ((found == 1)) || gaps+=("no Robot test for the package $(basename "$(dirname "${pkg}")")")
}

base_commit="$(git rev-parse --quiet --verify --end-of-options "${base}^{commit}")" ||
  not_verified "Unknown base ${base}: git fetch origin, or pass --base."
merge_base="$(git merge-base HEAD "${base_commit}" 2> /dev/null)" ||
  not_verified "No common ancestor with ${base}: pass the base this branch left from with --base."

{ git diff --no-renames --name-only --diff-filter=ACMR "${merge_base}" > "${logs}/changed" &&
  git ls-files --others --exclude-standard >> "${logs}/changed" &&
  git diff --no-renames --name-only --diff-filter=D "${merge_base}" > "${logs}/deleted"; } ||
  not_verified 'git could not list the changed files.'
mapfile -t changed < <(sort -u "${logs}/changed")
mapfile -t deleted < <(sort -u "${logs}/deleted")

plugin_changes=0
for file in "${changed[@]}" "${deleted[@]}"; do
  case ${file} in
    src/* | tests/* | packaging/*) plugin_changes=$((plugin_changes + 1)) ;;
  esac
done
((plugin_changes > 0)) ||
  not_verified "Nothing to verify: no change under src/, tests/ or packaging/ since ${base} ($((${#changed[@]} + ${#deleted[@]})) other changed path(s))."

printf 'verify-perl-plugin since %s: %d changed, %d deleted\n' "${base}" "${#changed[@]}" "${#deleted[@]}"

# 1. The pre-commit hooks, on the whole change. They check the staged files
# against HEAD: they run in a temporary repository whose HEAD is the merge base
# and whose index holds the change, sharing the objects of this one, so the
# real repository is left untouched.
hooks_git="${logs}/git"
objects="$(cd "$(git rev-parse --git-common-dir)/objects" && pwd)"
export_hooks_git() {
  GIT_DIR="${hooks_git}" GIT_WORK_TREE="${root}" "$@"
}
printf '%s\0' "${changed[@]}" "${deleted[@]}" > "${logs}/pathspec"
if { git init -q --bare "${hooks_git}" &&
  printf '%s\n' "${objects}" > "${hooks_git}/objects/info/alternates" &&
  git --git-dir="${hooks_git}" config core.bare false &&
  git --git-dir="${hooks_git}" update-ref HEAD "${merge_base}" &&
  export_hooks_git git read-tree HEAD &&
  export_hooks_git git add -A --pathspec-from-file="${logs}/pathspec" --pathspec-file-nul; } > "${logs}/hooks.log" 2>&1; then
  if export_hooks_git .githooks/pre-commit < /dev/null >> "${logs}/hooks.log" 2>&1; then
    report PASS 'pre-commit hooks'
  else
    report FAIL 'pre-commit hooks' "${logs}/hooks.log"
  fi
else
  report FAIL 'pre-commit hooks (could not stage the change in a temporary repository)' "${logs}/hooks.log"
fi

# 2. The review idioms, with the repository's own tool. A hit is fixed or
# justified in the PR: it does not change the result.
idioms='resources/tools/review-idioms.sh'
if [[ ! -x "${idioms}" ]]; then
  printf '%-5s %s\n' 'SKIP' "review idioms: no ${idioms} on this branch"
else
  "${idioms}" --base "${base}" > "${logs}/idioms.log" 2>&1
  case $? in
    0) report PASS 'review idioms' ;;
    1)
      printf '%-5s %s\n' 'WARN' "review idioms: $(grep -c '^ERROR' "${logs}/idioms.log") hit(s), fix each or justify it in the PR"
      sed 's/^/      /' "${logs}/idioms.log"
      ;;
    *) report FAIL 'review idioms (the tool failed)' "${logs}/idioms.log" ;;
  esac
fi

# 3. Robot: the tests of each touched package, selected as the CI does
# (.github/workflows/plugins.yml, .github/scripts/list-plugins-to-build-and-test.py),
# and each touched test folder.
declare -A seen_packages=()
declare -A seen_folders=()
src_changes=0
jq_ok=1
command -v jq > /dev/null 2>&1 || jq_ok=0
for file in "${changed[@]}" "${deleted[@]}"; do
  case ${file} in
    tests/resources/* | tests/*.py)
      gaps+=("test resources changed (${file}): every suite uses them, only the touched ones ran")
      ;;
    tests/centreon/plugins/*) ;; # unit tests, run by the pre-commit hook
    tests/*)
      if [[ -d "$(dirname "${file}")" ]]; then targets+=("$(dirname "${file}")"); fi
      ;;
    packaging/*/*)
      pkg="$(dirname "${file}")/pkg.json"
      if ((jq_ok == 1)) && [[ -f "${pkg}" ]]; then package_tests "${pkg}"; fi
      ;;
    src/centreon/plugins/*)
      src_changes=1
      gaps+=("framework changed (${file}): the plugins using it were not tested here, the CI tests them all")
      ;;
    src/*)
      src_changes=1
      folder="$(dirname "${file}")"
      while [[ "${folder}" =~ /(components|conf|custom|lib|mode|templates)$ ]]; do folder="$(dirname "${folder}")"; done
      folder="${folder#src/}"
      [[ -n "${seen_folders[${folder}]:-}" ]] && continue
      seen_folders[${folder}]=1
      mapfile -t packages < <(grep -rlIF --include pkg.json -- "${folder}" packaging)
      if ((${#packages[@]} == 0)); then
        gaps+=("no package lists ${folder}: no Robot test selected")
      elif ((${#packages[@]} > max_packages)); then
        gaps+=("shared code changed (${folder}): used by ${#packages[@]} packages, not tested here, the CI tests them")
      elif ((jq_ok == 1)); then
        for pkg in "${packages[@]}"; do package_tests "${pkg}"; done
      fi
      ;;
  esac
done
((jq_ok == 1)) || gaps+=('jq not found: the Robot tests of the touched packages were not selected')

mapfile -t targets < <(unique "${targets[@]}")
if ((${#targets[@]} > 0)); then
  step="robot (${targets[*]})"
  if command -v robot > /dev/null 2>&1; then
    timeout --kill-after=10 "${limit}" robot --exclude notauto --runemptysuite --outputdir "${logs}/robot" "${targets[@]}" > "${logs}/robot.log" 2>&1
    robot_report $? "${step}" "${logs}/robot.log"
  else
    gaps+=("Robot not run (${targets[*]}): no robot on PATH, see tests/README.md")
  fi
fi

if ((src_changes == 1)); then
  echo 'NOTE  the packaged plugin was not tested: tests/ARCHITECTURE.md#tests-on-the-package'
fi

if ((${#gaps[@]} > 0)); then
  echo 'Not checked:'
  printf '  - %s\n' "${gaps[@]}"
fi
if ((failed == 1 || ${#gaps[@]} > 0)); then
  keep_logs=1
  printf 'Logs: %s\n' "${logs}"
fi
if ((failed == 1)); then
  echo 'RESULT: FAIL'
  exit 1
fi
if ((${#gaps[@]} > 0)); then
  echo 'RESULT: PARTIAL'
  exit 3
fi
echo 'RESULT: PASS'
exit 0
