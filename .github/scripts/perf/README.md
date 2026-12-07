# Performance tracking of the Linux SNMP plugin

These scripts measure the CPU and memory used by one check of the Linux SNMP
plugin. The workflow `.github/workflows/perf.yml` runs them on every commit of
`develop` that can change the results, and publishes the history as charts on
GitHub Pages, under `perf/`.

## What is measured

There are four targets, in the same Debian trixie container
(`.github/docker/perf/Dockerfile`):

- `rust-musl`: the rust plugin, static musl build, which is the build that ships
- `rust-glibc`: the rust plugin, default glibc build
- `perl-fatpack`: the fatpacked Perl plugin, as the packaging job builds it
- `perl-connector`: the same Perl plugin, run through `centreon_connector_perl`

Each target runs three scenarios, taken from the robot tests of
`tests/os/linux/snmp`: CPU, storage and process count. snmpsim serves the
snmpwalk files of these tests.

Valgrind counts the metrics instead of timing them, so they do not depend on
the load or the hardware of the machine:

| Metric              | Tool                         | Targets          |
| ------------------- | ---------------------------- | ---------------- |
| `instructions`      | callgrind                    | all              |
| `heap_allocations`  | callgrind (allocation calls) | all              |
| `heap_total_bytes`  | DHAT                         | glibc, fatpack   |
| `heap_peak_bytes`   | DHAT                         | glibc, fatpack   |
| `mapped_peak_bytes` | massif `--pages-as-heap`     | all              |
| `snmp_requests`     | strace (UDP datagrams sent)  | all              |
| `max_rss_kb`        | GNU time, native run         | all, noisy (10%) |

For the connector, the metrics come from the child process that runs the second
of three checks: the connector kills the child of the last one when it quits.
Callgrind resets its counters when that child calls the plugin
(`--zero-before=Perl_call_pv`), because a forked child inherits the counters of
its parent.

The Perl hash seed is fixed (`PERL_HASH_SEED=0`, `PERL_PERTURB_KEYS=0`). With a
random seed, the instruction count of the Perl targets moves by about 1% from
one run to the next.

## Running locally

Prerequisites:

- docker
- cargo, with the `x86_64-unknown-linux-musl` target
- perl, with App::FatPacker, File::Copy::Recursive and JSON

Run from the repository root:

```bash
.github/scripts/perf/prepare.sh  # builds the targets in perf-work/
.github/scripts/perf/run.sh 3    # measures them 3 times, in the container
cat perf-work/out/summary.txt
```

`summary.txt` shows the spread of each metric across the repetitions.

## History

`perf_history.py entry` turns the measurements of one commit into an entry.
`perf_history.py merge` adds that entry to the history, `perf/data.json`.

The history lives in the published site itself. `.github/workflows/pages.yml`
downloads it, adds the new entry and deploys the whole site again. Each run
also keeps a copy as the `perf-history` artifact. To restore it, dispatch
`pages.yml` with the id of the run to restore it from.

To measure a past commit of `develop`, dispatch `perf.yml` with its SHA.

### Simulating the publication locally

After `run.sh`, these commands rebuild the site in `perf-work/sim/site`, with
the measurements given to two past commits so that the charts have two points:

```bash
W=perf-work/sim
URL=https://github.com/centreon/centreon-plugins
P=.github/scripts/perf/perf_history.py
for sha in $(git rev-parse HEAD~2 HEAD~1); do
  python3 -I "${P}" entry --runs perf-work/out/runs.csv \
    --environment perf-work/out/environment.json --repository-dir . \
    --repository-url "${URL}" --sha "${sha}" --output "${W}/entry-${sha}.json"
  python3 -I "${P}" merge --history "${W}/site/perf/data.json" \
    --entry "${W}/entry-${sha}.json" --repository-url "${URL}"
done
cp .github/pages/perf/index.html "${W}/site/perf/"
python3 -m http.server -d "${W}/site" 8000
```

The page is then at <http://localhost:8000/perf/>. It loads `data.json` with
`fetch`, which needs an HTTP server: opened as a file, it shows nothing.

## Pull requests

`perf.yml` also measures the pull requests that touch the same paths. It
measures the merge commit that GitHub builds for the pull request, so the
values are those the pull request would have once merged.
`perf_history.py compare` compares them with the last measured commit of
`develop` that the pull request is based on. Nothing is published:

- the job summary shows the changes of 0.5% or more, and every value in a
  collapsed table
- the `perf-report` artifact holds the page, with the history embedded and the
  pull request as its last point. Unzip it and open `index.html`: it needs no
  network access.

To simulate a pull request, after the commands of
[Simulating the publication locally](#simulating-the-publication-locally):

```bash
python3 -I "${P}" entry --runs perf-work/out/runs.csv \
  --environment perf-work/out/environment.json --repository-dir . \
  --repository-url "${URL}" --sha "$(git rev-parse HEAD)" \
  --pull-request 9999 --title 'Test pull request' --output "${W}/entry-pr.json"
python3 -I "${P}" compare --history "${W}/site/perf/data.json" \
  --entry "${W}/entry-pr.json" --repository-dir . --base HEAD~1 \
  --page .github/pages/perf/index.html --report "${W}/report.md" \
  --preview-dir "${W}/perf-report"
```

`report.md` is the job summary, and `perf-report/index.html` the page of the
artifact. With the same `runs.csv` as the history, every change is +0.00%: edit
some values in a copy of it to see the report flag them. A `--history` that does
not exist shows the report of a first run, with nothing to compare with.
