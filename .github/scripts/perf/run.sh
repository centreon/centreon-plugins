#!/usr/bin/env bash
set -euo pipefail

# Measures the CPU (instructions) and memory (heap, mapped memory, RSS) used by
# one check of the Linux SNMP plugins, rust and perl, on fixed scenarios served
# by snmpsim from the snmpwalk files of the robot tests.
#
# The values come from valgrind, which counts rather than times: they do not
# depend on the load or the hardware of the machine, so that a change of a
# fraction of a percent between two commits is visible.
#
# Usage: run.sh [REPETITIONS]
# Environment:
#   REPO_DIR   sources of the scenarios (default: this repository)
#   WORK_DIR   targets built by prepare.sh, and outputs (default:
#              REPO_DIR/perf-work)
# Prerequisites: docker, the targets built by prepare.sh.
#
# Every target runs in the container of .github/docker/perf, so that they share
# the same perl, libc and valgrind: the script builds the image and runs itself
# in it.
#
# Output, in WORK_DIR/out:
#   runs.csv           one line per target, scenario, repetition and metric
#   environment.json   versions the measurements depend on besides the code
#   summary.txt        min / max / spread per target, scenario and metric
#   raw/               the raw outputs of every tool

REPETITIONS="${1:-1}"
SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
REPO_DIR="${REPO_DIR:-$(cd "${SCRIPT_DIR}/../../.." && pwd)}"
WORK_DIR="${WORK_DIR:-${REPO_DIR}/perf-work}"
OUT_DIR="${WORK_DIR}/out"
# Mounted on the default state directory of the perl plugins, which the
# connector package creates: the plugins write their cache files where they do
# in production
STATE_DIR="${WORK_DIR}/state"
SNMPSIM_DIR="${WORK_DIR}/snmpsim"
IMAGE='centreon-plugins-perf'

if [[ "${PERF_IN_CONTAINER:-}" != true ]]; then
  docker build --quiet --tag "${IMAGE}" "${REPO_DIR}/.github/docker/perf" > /dev/null
  rm -rf "${OUT_DIR}" "${STATE_DIR}" "${SNMPSIM_DIR}"
  mkdir -p "${OUT_DIR}" "${STATE_DIR}" "${SNMPSIM_DIR}"
  # Fixed paths: the paths of the plugin and of the collections end up in
  # memory, so that their length moves the heap and the instruction counts
  exec docker run --rm --user "$(id -u):$(id -g)" \
    --env PERF_IN_CONTAINER=true --env REPO_DIR=/perf/repo --env WORK_DIR=/perf/work \
    --volume "${REPO_DIR}:/perf/repo:ro" --volume "${WORK_DIR}:/perf/work" \
    --volume "${STATE_DIR}:/var/lib/centreon/centplugins" \
    "${IMAGE}" /perf/repo/.github/scripts/perf/run.sh "${REPETITIONS}"
fi

COLLECTIONS="${REPO_DIR}/rust-plugins/rs-collections/applications-protocol-snmp"
PERL_PLUGIN="${WORK_DIR}/fatpack-src/build/centreon-plugin-Operatingsystems-Linux-Snmp/centreon_linux_snmp.pl"
CONNECTOR='/usr/lib64/centreon-connector/centreon_connector_perl'
# Checks sent to each connector session: the second one is measured, see
# check_log
CONNECTOR_CHECKS=3
RUST_SNMP_ARGS='--hostname=127.0.0.1 --port=2024 --snmp-version=2c'
PERL_SNMP_ARGS='--plugin=os::linux::snmp::plugin --hostname=127.0.0.1 --snmp-port=2024 --snmp-version=2c --snmp-timeout=1'

# Targets: name -> command
declare -A TARGETS=(
  [rust-glibc]="${WORK_DIR}/target/release/centreon-plugin-rust-snmp"
  [rust-musl]="${WORK_DIR}/target/x86_64-unknown-linux-musl/release/centreon-plugin-rust-snmp"
  [perl-fatpack]="${PERL_PLUGIN}"
  [perl-connector]="${PERL_PLUGIN}"
)
# Family of each target, which selects the arguments of the scenarios
declare -A FAMILY=(
  [rust-glibc]=rust
  [rust-musl]=rust
  [perl-fatpack]=perl
  [perl-connector]=perl
)
# How a target runs: as a process per check, or through the perl connector
declare -A RUNNER=(
  [rust-glibc]=standalone
  [rust-musl]=standalone
  [perl-fatpack]=standalone
  [perl-connector]=connector
)
# Targets the DHAT heap profiler can instrument, for the bytes allocated and
# the heap peak. DHAT replaces malloc through a preloaded shared object, which a
# static executable cannot load (rust-musl), and a forked child inherits its
# counters (perl-connector). The allocation count comes from callgrind, which
# works for every target.
declare -A DHAT_CAPABLE=(
  [rust-glibc]=true
  [rust-musl]=false
  [perl-fatpack]=true
  [perl-connector]=false
)

# Scenarios: "<family>:<name>" -> plugin arguments. The rust ones come from the
# cgs-* robot tests, the perl ones are the functional equivalents from the same
# robot files, on the same snmpwalk:
#   linux-storage       the perl default storage types are the rust filter-out
#   linux-processcount  the rust collection reads the memory and the CPU of each
#                       process: perl needs --memory --cpu for that, and keeps
#                       the CPU counters in a state file, which the warm-up run
#                       creates
SCENARIO_NAMES=(linux-cpu linux-processcount linux-storage)
declare -A SCENARIOS=(
  [rust:linux-cpu]="-j ${COLLECTIONS}/cpu.json ${RUST_SNMP_ARGS} --snmp-community=os/linux/snmp/network-interfaces"
  [rust:linux-storage]="-j ${COLLECTIONS}/storage.json ${RUST_SNMP_ARGS} --snmp-community=os/linux/snmp/linux --filter-out=([mM]emory|Swap)"
  [rust:linux-processcount]="-j ${COLLECTIONS}/processcount.json ${RUST_SNMP_ARGS} --snmp-community=os/linux/snmp/linux"
  [perl:linux-cpu]="${PERL_SNMP_ARGS} --mode=cpu --snmp-community=os/linux/snmp/network-interfaces"
  [perl:linux-storage]="${PERL_SNMP_ARGS} --mode=storage --snmp-community=os/linux/snmp/linux"
  [perl:linux-processcount]="${PERL_SNMP_ARGS} --mode=processcount --snmp-community=os/linux/snmp/linux --memory --cpu"
)

# Fixed environment, so that its size does not move the instruction counts.
# Perl randomizes the hash seed and the key order on every run, which moves its
# instruction count by about 1 %: fixed, the count is exact to a few
# instructions. The connector inherits it from the driver.
run_clean() {
  env -i PATH=/usr/bin:/bin LANG=C PERL_HASH_SEED=0 PERL_PERTURB_KEYS=0 "$@"
}

# Parse a valgrind number like "1,234,567"
to_int() {
  echo "${1//,/}"
}

# Fail when a plugin ends in the UNKNOWN state or worse: the scenario does not
# run as intended, and its measurements would be meaningless
check_status() {
  local status="${1}" target="${2}" scenario="${3}" output="${4}"
  if ((status > 2)); then
    echo "${target} ${scenario}: exit status ${status}" >&2
    cat "${output}" >&2
    exit 1
  fi
}

# Valgrind log of the child that ran the second check of the connector session.
# The log files are named <prefix>.<pid>.log. The check children are the
# processes with a parent and no child among them: the main process is the only
# one without a logged parent, and the process that holds the perl interpreter
# (connector 26.10 on) has the check children. The first check may still pay
# for some start-up work, and the connector kills the child of the last one
# when it quits, before valgrind writes its counters.
# Usage: check_log <directory> <prefix>
check_log() {
  local dir="${1}" prefix="${2}"
  local -a pids checks=()
  local -A parent
  mapfile -t pids < <(printf '%s\n' "${dir}/${prefix}".*.log | sed -E 's/.*\.([0-9]+)\.log$/\1/' | sort -n)
  local pid
  for pid in "${pids[@]}"; do
    parent[${pid}]="$(awk '/Parent PID:/ {print $NF; exit}' "${dir}/${prefix}.${pid}.log")"
  done
  for pid in "${pids[@]}"; do
    if [[ -n "${parent[${parent[${pid}]}]+set}" && " ${parent[*]} " != *" ${pid} "* ]]; then
      checks+=("${pid}")
    fi
  done
  if ((${#checks[@]} < 2)); then
    echo "fewer than 2 check children in ${dir}" >&2
    return 1
  fi
  local log="${dir}/${prefix}.${checks[1]}.log"
  if [[ ! -s "${log%.log}.out" ]]; then
    echo "${log}: valgrind wrote no output, the check child did not end normally" >&2
    return 1
  fi
  echo "${log}"
}

# Appends one CSV line per metric of a measurement
# Usage: record <target> <scenario> <repetition> [<metric> <value>]...
record() {
  local target="${1}" scenario="${2}" rep="${3}"
  shift 3
  while (($# > 0)); do
    echo "${target},${scenario},${rep},${1},${2:-NA}" >> "${OUT_DIR}/runs.csv"
    shift 2
  done
}

measure_standalone() {
  local target="${1}" scenario="${2}" rep="${3}" work="${4}"
  local bin="${TARGETS[${target}]}"
  local -a args
  read -r -a args <<< "${SCENARIOS[${FAMILY[${target}]}:${scenario}]}"

  # Warm-up: fills the page cache and creates the state files, so that every
  # measured run does the same work
  run_clean "${bin}" "${args[@]}" > /dev/null || true

  # Native run: max RSS, and the number of UDP datagrams sent (SNMP requests)
  local status=0
  run_clean /usr/bin/time -f '%M' -o "${work}/time.txt" "${bin}" "${args[@]}" > "${work}/stdout.txt" || status=$?
  check_status "${status}" "${target}" "${scenario}" "${work}/stdout.txt"
  local rss_kb snmp_requests
  rss_kb="$(tail -n 1 "${work}/time.txt")"
  run_clean strace -f -qq -e trace=sendto,sendmsg -o "${work}/strace.txt" "${bin}" "${args[@]}" > /dev/null || true
  snmp_requests="$(grep -cE '^[0-9 ]*(sendto|sendmsg)\(' "${work}/strace.txt" || true)"

  # Instructions and allocation count
  run_clean valgrind --tool=callgrind --callgrind-out-file="${work}/callgrind.out" \
    "${bin}" "${args[@]}" > /dev/null 2> "${work}/callgrind.err" || true
  local instructions allocations
  instructions="$(awk '/Collected :/ {print $NF}' "${work}/callgrind.err")"
  allocations="$(python3 -I "${SCRIPT_DIR}/callgrind_allocations.py" "${work}/callgrind.out")"

  # Peak of the memory mapped by the process (heap, stacks, allocator arenas,
  # code excluded), at page level: works on static executables too
  run_clean valgrind --tool=massif --pages-as-heap=yes --massif-out-file="${work}/massif.out" \
    "${bin}" "${args[@]}" > /dev/null 2> "${work}/massif.err" || true
  local mapped_peak
  mapped_peak="$(grep -oP 'mem_heap_B=\K[0-9]+' "${work}/massif.out" | sort -n | tail -n 1)"

  # Bytes allocated and heap peak, for the targets DHAT can instrument
  local heap_total='' heap_peak=''
  if [[ "${DHAT_CAPABLE[${target}]}" == true ]]; then
    run_clean valgrind --tool=dhat --dhat-out-file="${work}/dhat.json" \
      "${bin}" "${args[@]}" > /dev/null 2> "${work}/dhat.err" || true
    # ==PID== Total:     41,099 bytes in 351 blocks
    # ==PID== At t-gmax: 16,494 bytes in 101 blocks
    heap_total="$(to_int "$(awk '$2 == "Total:" {print $3}' "${work}/dhat.err")")"
    heap_peak="$(to_int "$(awk '$3 == "t-gmax:" {print $4}' "${work}/dhat.err")")"
  fi

  record "${target}" "${scenario}" "${rep}" \
    instructions "${instructions}" heap_allocations "${allocations}" \
    heap_total_bytes "${heap_total}" heap_peak_bytes "${heap_peak}" \
    mapped_peak_bytes "${mapped_peak}" max_rss_kb "${rss_kb}" snmp_requests "${snmp_requests}"
}

# The connector compiles the plugin once, on the first check, in the process
# that holds the perl interpreter, then forks a child per check
# (child-max-reuse-script defaults to 1). The metrics come from one of these
# children, see check_log.
measure_connector() {
  local target="${1}" scenario="${2}" rep="${3}" work="${4}"
  local command="${TARGETS[${target}]} ${SCENARIOS[${FAMILY[${target}]}:${scenario}]}"
  local -a driver=(python3 -I "${SCRIPT_DIR}/connector_driver.py" --command "${command}")
  local -a connector=("${CONNECTOR}" --log-file="${work}/connector.log")

  # Warm-up: creates the state files
  run_clean "${driver[@]}" -- "${connector[@]}" || true

  # Native run: max RSS of the connector and of its children, which it waits
  # for. The driver checks the exit code and the output of every check.
  if ! run_clean "${driver[@]}" --repeat "${CONNECTOR_CHECKS}" --output "${work}/stdout.txt" \
    -- /usr/bin/time -f '%M' -o "${work}/time.txt" "${connector[@]}" 2> "${work}/driver.err"; then
    echo "${target} ${scenario}: the connector run failed" >&2
    cat "${work}/driver.err" >&2
    exit 1
  fi
  local rss_kb snmp_requests
  rss_kb="$(tail -n 1 "${work}/time.txt")"
  run_clean "${driver[@]}" --repeat "${CONNECTOR_CHECKS}" \
    -- strace -f -qq -e trace=sendto,sendmsg -o "${work}/strace.txt" "${connector[@]}" || true
  snmp_requests="$(($(grep -cE '^[0-9 ]*(sendto|sendmsg)\(' "${work}/strace.txt" || true) / CONNECTOR_CHECKS))"

  # Per check: callgrind resets its counters when the child calls the perl
  # plugin (Embed::Persistent::run_file, through call_pv), so that the child
  # does not count what it inherited from the main process
  run_clean "${driver[@]}" --repeat "${CONNECTOR_CHECKS}" \
    -- valgrind --tool=callgrind --zero-before=Perl_call_pv \
    --log-file="${work}/callgrind.%p.log" --callgrind-out-file="${work}/callgrind.%p.out" \
    "${connector[@]}" || true
  local callgrind_log instructions allocations
  callgrind_log="$(check_log "${work}" callgrind)"
  instructions="$(awk '/Collected :/ {print $NF}' "${callgrind_log}")"
  allocations="$(python3 -I "${SCRIPT_DIR}/callgrind_allocations.py" "${callgrind_log%.log}.out")"

  # Mapped memory peak of the check child
  run_clean "${driver[@]}" --repeat "${CONNECTOR_CHECKS}" \
    -- valgrind --tool=massif --pages-as-heap=yes \
    --log-file="${work}/massif.%p.log" --massif-out-file="${work}/massif.%p.out" "${connector[@]}" || true
  local massif_log mapped_peak
  massif_log="$(check_log "${work}" massif)"
  mapped_peak="$(grep -oP 'mem_heap_B=\K[0-9]+' "${massif_log%.log}.out" | sort -n | tail -n 1)"

  record "${target}" "${scenario}" "${rep}" \
    instructions "${instructions}" heap_allocations "${allocations}" \
    mapped_peak_bytes "${mapped_peak}" max_rss_kb "${rss_kb}" snmp_requests "${snmp_requests}"
}

# The rust targets are built on the machine running this script, the glibc one
# against its glibc, and run here: fail clearly when that glibc is newer than the
# one of the container, rather than with an obscure error in the middle of the
# measurements. ldd reports the missing versions but exits with 0.
MISSING_GLIBC="$(ldd "${TARGETS[rust-glibc]}" 2>&1 | grep -o "GLIBC_[0-9.]*' not found" | sort -u || true)"
if [[ -n "${MISSING_GLIBC}" ]]; then
  echo "rust-glibc needs ${MISSING_GLIBC//\' not found/}, the container has $(ldd --version | head -n 1)." >&2
  echo 'Build it against an older glibc, or move .github/docker/perf to a newer distribution.' >&2
  exit 1
fi

# The community of a scenario is the path of its snmpwalk file under tests/.
# snmpsim indexes every file of its data directory before it answers, which
# takes minutes for the whole of tests/: it only gets the files of the
# scenarios, under the same paths.
SNMPSIM_DATA_DIR="${SNMPSIM_DIR}/data"
for arguments in "${SCENARIOS[@]}"; do
  if ! [[ "${arguments}" =~ --snmp-community=([^ ]+) ]]; then
    echo "no --snmp-community in: ${arguments}" >&2
    exit 1
  fi
  community="${BASH_REMATCH[1]}"
  install -D -m 644 "${REPO_DIR}/tests/${community}.snmpwalk" "${SNMPSIM_DATA_DIR}/${community}.snmpwalk"
done
/opt/snmpsim/bin/snmpsim-command-responder --agent-udpv4-endpoint=127.0.0.1:2024 \
  --data-dir="${SNMPSIM_DATA_DIR}" --cache-dir="${SNMPSIM_DIR}/cache" \
  --logging-method=file:"${SNMPSIM_DIR}/snmpsim.log" &
SNMPSIM_PID=$!
trap 'kill "${SNMPSIM_PID}"' EXIT
# 0100007F:07E8 is 127.0.0.1:2024 in /proc/net/udp
if ! timeout 60 bash -c 'until grep -q " 0100007F:07E8 " /proc/net/udp; do sleep 0.5; done'; then
  echo 'snmpsim does not listen on 127.0.0.1:2024' >&2
  cat "${SNMPSIM_DIR}/snmpsim.log" >&2
  exit 1
fi

find "${STATE_DIR}" -mindepth 1 -delete
echo 'target,scenario,repetition,metric,value' > "${OUT_DIR}/runs.csv"

# What the measurements depend on besides the code: a change here moves the
# values without any commit being the cause, and the page marks it
python3 -I - "${OUT_DIR}/environment.json" << EOF
import json, sys
json.dump({
    "rustc": "$(< "${WORK_DIR}/target/rustc-version.txt")",
    "os": "$(. /etc/os-release && echo "${PRETTY_NAME}")",
    "perl": "$(perl -e 'print $^V')",
    "connector": "$(dpkg-query -W -f '${Version}' centreon-connector-perl)",
    "valgrind": "$(valgrind --version)",
}, open(sys.argv[1], "w"), indent=2)
EOF

for TARGET in $(printf '%s\n' "${!TARGETS[@]}" | sort); do
  for SCENARIO in "${SCENARIO_NAMES[@]}"; do
    for ((REP = 1; REP <= REPETITIONS; REP++)); do
      echo "==> ${TARGET} ${SCENARIO} ${REP}/${REPETITIONS}"
      WORK="${OUT_DIR}/raw/${TARGET}/${SCENARIO}/${REP}"
      mkdir -p "${WORK}"
      "measure_${RUNNER[${TARGET}]}" "${TARGET}" "${SCENARIO}" "${REP}" "${WORK}"
    done
  done
done

python3 -I "${SCRIPT_DIR}/summarize.py" "${OUT_DIR}/runs.csv" "${OUT_DIR}/summary.txt"
cat "${OUT_DIR}/summary.txt"
