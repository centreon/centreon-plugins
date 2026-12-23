#!/usr/bin/env bash
# Tests for verify.sh, against a stub pre-commit hook and robot in a
# temporary git repository laid out like centreon-plugins. Needs bash, git
# and jq only:
#   .claude/skills/verify-perl-plugin/test-verify.sh
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${here}/verify.sh"
IDIOMS="${here}/../../../resources/tools/review-idioms.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
export TMPDIR="${TMP}"

failures=0
total=0

check() {
  local expected="$1" actual="$2" label="$3"
  total=$((total + 1))
  if [[ "${actual}" != "${expected}" ]]; then
    failures=$((failures + 1))
    printf 'FAIL (expected %s, got %s): %s\n' "${expected}" "${actual}" "${label}"
  fi
}

# Prints yes when the last output has a line matching the regex $1.
said() {
  grep -Eq -- "$1" "${TMP}/out" && echo yes || echo no
}

# Prints yes when the stub calls log has a line matching the regex $1.
called() {
  grep -Eq -- "$1" "${CALLS}" 2> /dev/null && echo yes || echo no
}

# Runs verify.sh in the repository with the stub PATH; prints its exit code.
verify() {
  local rc=0
  : > "${CALLS}"
  (cd "${repo}" && PATH="${STUB_PATH}" "${SCRIPT}" "$@") > "${TMP}/out" 2>&1 || rc=$?
  echo "${rc}"
}

commit() {
  git -C "${repo}" add -A
  git -C "${repo}" -c commit.gpgsign=false commit -qm "$1"
}

# --- A repository laid out like centreon-plugins, with stubs. --------------
repo="${TMP}/repo"
bin="${TMP}/bin"
export CALLS="${TMP}/calls"
mkdir -p "${bin}" "${repo}/.githooks" "${repo}/resources/tools" \
  "${repo}/src/network/foo/snmp/mode" "${repo}/src/network/bar/snmp/mode" \
  "${repo}/src/snmp_standard/mode" "${repo}/src/centreon/plugins" \
  "${repo}/tests/network/foo/snmp" "${repo}/tests/resources" \
  "${repo}/packaging/centreon-plugin-Network-Foo-Snmp" "${repo}/packaging/centreon-plugin-Network-Bar-Snmp"
cp "${IDIOMS}" "${repo}/resources/tools/review-idioms.sh"

cat > "${repo}/.githooks/pre-commit" << 'HOOK'
#!/usr/bin/env bash
git diff --cached --name-only | sed 's/^/hook-staged /' >> "${CALLS}"
[[ -z "${STUB_HOOK_FAIL:-}" ]] || { echo 'ERROR: File src/x.pm does not compile'; exit 1; }
exit 0
HOOK
chmod +x "${repo}/.githooks/pre-commit"

cat > "${bin}/robot" << 'STUB'
#!/usr/bin/env bash
printf 'robot %s\n' "$*" >> "${CALLS}"
if [[ -n "${STUB_SLEEP:-}" ]]; then sleep 30; fi
if [[ -n "${STUB_FAIL:-}" ]]; then printf '%b\n' "${STUB_OUT:-| FAIL |}"; exit 1; fi
exit 0
STUB
chmod +x "${bin}/robot"
mkdir -p "${TMP}/nobin"
for tool in bash sh env git jq awk sed grep sort head tail mktemp dirname basename rm cat id tr cut wc cp mkdir chmod ls timeout sleep seq; do
  ln -s "$(command -v "${tool}")" "${TMP}/nobin/${tool}"
done
STUB_PATH="${bin}:${TMP}/nobin"

printf 'package network::foo::snmp::plugin;\n1;\n' > "${repo}/src/network/foo/snmp/plugin.pm"
printf 'package network::foo::snmp::mode::cpu;\n1;\n' > "${repo}/src/network/foo/snmp/mode/cpu.pm"
printf 'package network::bar::snmp::plugin;\n1;\n' > "${repo}/src/network/bar/snmp/plugin.pm"
printf 'package network::bar::snmp::mode::cpu;\n1;\n' > "${repo}/src/network/bar/snmp/mode/cpu.pm"
printf 'package snmp_standard::mode::uptime;\n1;\n' > "${repo}/src/snmp_standard/mode/uptime.pm"
printf 'package centreon::plugins::misc;\n1;\n' > "${repo}/src/centreon/plugins/misc.pm"
printf '*** Test Cases ***\n' > "${repo}/tests/network/foo/snmp/cpu.robot"
printf '*** Keywords ***\n' > "${repo}/tests/resources/resources.resource"
printf '{"pkg_name": "centreon-plugin-Network-Foo-Snmp", "files": ["network/foo/snmp/"]}\n' \
  > "${repo}/packaging/centreon-plugin-Network-Foo-Snmp/pkg.json"
printf '{"pkg_name": "centreon-plugin-Network-Bar-Snmp", "files": ["centreon/plugins/snmp.pm", "network/bar/snmp/"]}\n' \
  > "${repo}/packaging/centreon-plugin-Network-Bar-Snmp/pkg.json"
for n in $(seq 1 11); do
  mkdir -p "${repo}/packaging/centreon-plugin-Shared-${n}"
  printf '{"pkg_name": "centreon-plugin-Shared-%s", "files": ["snmp_standard/mode/uptime.pm"]}\n' "${n}" \
    > "${repo}/packaging/centreon-plugin-Shared-${n}/pkg.json"
done
printf 'readme\n' > "${repo}/README.md"
git -C "${repo}" init -q -b develop
git -C "${repo}" config user.email test@example.com
git -C "${repo}" config user.name test
commit 'base'
git -C "${repo}" update-ref refs/remotes/origin/develop HEAD
git -C "${repo}" switch -qc feature

reset_branch() {
  git -C "${repo}" reset -q --hard origin/develop
  git -C "${repo}" clean -qfd
}

# --- Options and setup. ------------------------------------------------------
check 2 "$(verify --bogus)" 'unknown option'
check yes "$(said '^RESULT: NOT VERIFIED$')" 'unknown option: result line'
check 2 "$(verify --base)" '--base without a value'
check 2 "$(verify --base origin/nope)" 'unknown base'
check yes "$(said 'git fetch origin')" 'unknown base: hint'
check 0 "$(verify --help)" '--help'
check 2 "$(verify --image testing:alma9)" '--image is no longer an option'
git -C "${repo}" switch -q --orphan lonely
git -C "${repo}" checkout -q develop -- .githooks src
git -C "${repo}" -c commit.gpgsign=false commit -qm lonely
check 2 "$(verify)" 'no merge base'
check yes "$(said 'No common ancestor with origin/develop')" 'no merge base: said'
git -C "${repo}" switch -q feature

# --- Nothing to verify. -----------------------------------------------------
check 2 "$(verify)" 'no change'
printf 'readme 2\n' > "${repo}/README.md"
check 2 "$(verify)" 'change outside src/, tests/ and packaging/'
check yes "$(said '1 other changed path')" 'other paths counted'
reset_branch

# --- A clean mode change: hooks, idioms, Robot of its plugin. ---------------
printf 'package network::foo::snmp::mode::cpu;\nmy $x = 1;\n1;\n' > "${repo}/src/network/foo/snmp/mode/cpu.pm"
commit 'cpu'
check 0 "$(verify)" 'committed mode change: PASS'
check yes "$(called '^hook-staged src/network/foo/snmp/mode/cpu.pm$')" 'hook sees the committed change'
check yes "$(called '^robot .*tests/network/foo/snmp$')" 'robot runs the plugin test folder'
check yes "$(said 'packaged plugin was not tested')" 'package note'
check no "$(said '^Logs:')" 'PASS: no log directory kept'
check '' "$(git -C "${repo}" diff --cached --name-only)" 'real index untouched'

# Uncommitted and untracked files are part of the change.
printf 'package network::foo::snmp::mode::memory;\n1;\n' > "${repo}/src/network/foo/snmp/mode/memory.pm"
printf 'package network::foo::snmp::plugin;\n# changed\n1;\n' > "${repo}/src/network/foo/snmp/plugin.pm"
check 0 "$(verify)" 'uncommitted and untracked: PASS'
check yes "$(called '^hook-staged src/network/foo/snmp/mode/memory.pm$')" 'hook sees the untracked file'
check yes "$(called '^hook-staged src/network/foo/snmp/plugin.pm$')" 'hook sees the uncommitted change'
check '' "$(git -C "${repo}" diff --cached --name-only)" 'real index still untouched'
check '?? src/network/foo/snmp/mode/memory.pm' "$(git -C "${repo}" status --porcelain -- src/network/foo/snmp/mode/memory.pm)" 'untracked file stays untracked'
reset_branch

# --- Failures. ----------------------------------------------------------------
printf 'package network::foo::snmp::mode::cpu;\nmy $y = 2;\n1;\n' > "${repo}/src/network/foo/snmp/mode/cpu.pm"
check 1 "$(STUB_HOOK_FAIL=1 verify)" 'hook failure: FAIL'
check yes "$(said 'does not compile')" 'hook failure: excerpt'
check 1 "$(STUB_FAIL=1 verify)" 'robot failure: FAIL'
check yes "$(said '\| FAIL \|')" 'robot failure: excerpt'
check yes "$(said '^Logs:')" 'FAIL: log directory kept'
check 1 "$(VERIFY_PERL_PLUGIN_TIMEOUT=2 STUB_SLEEP=1 verify)" 'robot hangs: FAIL'
check yes "$(said 'TIMEOUT after 2s')" 'robot hangs: timeout said'
check 1 "$(STUB_FAIL=1 STUB_OUT="| FAIL |\nCan't locate FindBin.pm in @INC (you may need to install the FindBin module)" verify)" 'robot, module outside src/ missing: still FAIL'
check yes "$(said 'NOTE the environment lacks Perl modules \(FindBin.pm\)')" 'robot, module outside src/ missing: noted'
check 1 "$(STUB_FAIL=1 STUB_OUT="Can't locate network/foo/snmp/mode/gone.pm in @INC" verify)" 'robot, module of src/ missing: FAIL'
check no "$(said 'NOTE the environment')" 'robot, module of src/ missing: no environment note'
reset_branch

# --- Review idioms, with resources/tools/review-idioms.sh. -----------------
printf "package network::foo::snmp::mode::cpu;\nmy \$x;\nif (defined(\$x) && \$x ne '') {}\n1;\n" > "${repo}/src/network/foo/snmp/mode/cpu.pm"
check 0 "$(verify)" 'idiom hit: does not change the result'
check yes "$(said "ERROR src/network/foo/snmp/mode/cpu.pm:3: if \\(defined")" 'idiom hit: file and line'
check yes "$(said 'FIX  is_not_empty')" 'idiom hit: fix shown'
check yes "$(said '^WARN  review idioms: 1 hit')" 'idiom hit: counted in a WARN line'
printf "package network::foo::snmp::mode::memory;\nmy \$s = sprintf('fixed');\n1;\n" > "${repo}/src/network/foo/snmp/mode/memory.pm"
check yes "$(verify > /dev/null; said 'ERROR src/network/foo/snmp/mode/memory.pm:2:')" 'idiom hit in an untracked file'
rm "${repo}/resources/tools/review-idioms.sh"
check 0 "$(verify)" 'idiom tool missing: does not change the result'
check yes "$(said '^SKIP  review idioms: no resources/tools/review-idioms.sh')" 'idiom tool missing: said'
git -C "${repo}" checkout -q -- resources
reset_branch

# --- What Robot cannot cover. --------------------------------------------------
printf 'package network::bar::snmp::mode::cpu;\n# x\n1;\n' > "${repo}/src/network/bar/snmp/mode/cpu.pm"
check 3 "$(verify)" 'package without tests: PARTIAL'
check yes "$(said 'no Robot test for the package centreon-plugin-Network-Bar-Snmp')" 'package without tests: said'
check no "$(called '^robot')" 'package without tests: robot not run'
reset_branch
mkdir -p "${repo}/src/network/baz/snmp"
printf 'package network::baz::snmp::plugin;\n1;\n' > "${repo}/src/network/baz/snmp/plugin.pm"
check 3 "$(verify)" 'plugin in no package: PARTIAL'
check yes "$(said 'no package lists network/baz/snmp')" 'plugin in no package: said'
reset_branch
printf 'package snmp_standard::mode::uptime;\n# x\n1;\n' > "${repo}/src/snmp_standard/mode/uptime.pm"
check 3 "$(verify)" 'shared code: PARTIAL'
check yes "$(said 'shared code changed \(snmp_standard\): used by 11 packages')" 'shared code: said'
reset_branch
printf '{"pkg_name": "centreon-plugin-Network-Foo-Snmp", "files": ["network/foo/snmp/"], "x": 1}\n' \
  > "${repo}/packaging/centreon-plugin-Network-Foo-Snmp/pkg.json"
check 0 "$(verify)" 'package change: PASS'
check yes "$(called '^robot .*tests/network/foo/snmp$')" 'package change: its tests run'
reset_branch
git -C "${repo}" rm -q src/network/foo/snmp/mode/cpu.pm
check 0 "$(verify)" 'deleted file: PASS'
check yes "$(called '^hook-staged src/network/foo/snmp/mode/cpu.pm$')" 'deleted file: the hook sees it'
check yes "$(called '^robot .*tests/network/foo/snmp$')" 'deleted file: its plugin tests run'
reset_branch
printf 'package centreon::plugins::misc;\n# x\n1;\n' > "${repo}/src/centreon/plugins/misc.pm"
check 3 "$(verify)" 'framework: PARTIAL'
check yes "$(said 'framework changed')" 'framework: said'
reset_branch
printf '*** Keywords ***\n# x\n' > "${repo}/tests/resources/resources.resource"
check 3 "$(verify)" 'test resources: PARTIAL'
reset_branch
printf '*** Test Cases ***\n# x\n' > "${repo}/tests/network/foo/snmp/cpu.robot"
check 0 "$(verify)" 'test change alone: PASS'
check yes "$(called '^robot .*tests/network/foo/snmp$')" 'test change: its folder runs'
reset_branch

# --- Robot not installed. ----------------------------------------------------
printf 'package network::foo::snmp::mode::cpu;\n# x\n1;\n' > "${repo}/src/network/foo/snmp/mode/cpu.pm"
rm "${bin}/robot"
check 3 "$(verify)" 'no robot: PARTIAL'
check yes "$(said 'Robot not run \(tests/network/foo/snmp\): no robot on PATH')" 'no robot: said'
reset_branch

printf '%d/%d checks passed\n' "$((total - failures))" "${total}"
((failures == 0))
