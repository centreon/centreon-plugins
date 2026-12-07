"""Maintain the performance history published on GitHub Pages.

  entry    builds the history entry of one commit, from the measurements of
           run.sh (runs.csv, environment.json) and the commit metadata of git
  merge    adds an entry to the history (data.json), replacing any previous
           entry of the same commit, and keeps the entries in the order of the
           commits on the branch
  compare  compares the entry of a pull request with the history: writes a
           Markdown report, and a preview of the page whose last point is the
           pull request

The history is a JSON object:

  {
    "repository": "https://github.com/<owner>/<name>",
    "entries": [
      {
        "commit": {"sha", "title", "date", "url", "pull_request"},
        "environment": {"rustc", "os", "perl", "connector", "valgrind"},
        "results": {"<target>/<scenario>/<metric>": value}
      }
    ]
  }

The entry of a pull request also has "preview": true, and its commit is the
merge commit GitHub builds for the pull request, with the title and the URL of
the pull request.
"""

import argparse
import csv
import json
import os
import re
import subprocess
from collections import defaultdict
from statistics import median
from typing import TextIO

# Squash merges end their title with "(#1234)", merge commits start with
# "Merge pull request #1234"
PULL_REQUEST = re.compile(r"\(#(\d+)\)$|^Merge pull request #(\d+)")
# Changes from this ratio on are highlighted, as on the page
SIGNIFICANT = 0.005
# Moves by up to 10 % from one run to the next: shown, never highlighted
NOISY_METRICS = {"max_rss_kb"}
METRIC_ORDER = ["instructions", "heap_allocations", "heap_total_bytes", "heap_peak_bytes", "mapped_peak_bytes", "snmp_requests", "max_rss_kb"]
# Placeholder of the page where the preview embeds its history: a page opened
# from a file cannot fetch data.json next to it
EMBEDDED_HISTORY = '<script id="embedded-history" type="application/json"></script>'


def git(repository_dir: str, *args: str) -> str:
    return subprocess.run(["git", "-C", repository_dir, *args], check=True, capture_output=True, text=True).stdout.strip()


def build_entry(
    runs_path: str,
    environment_path: str,
    repository_dir: str,
    sha: str,
    repository_url: str,
    pull_request_number: int | None = None,
    pull_request_title: str | None = None,
) -> dict:
    values: dict[str, list[int]] = defaultdict(list)
    with open(runs_path, newline="") as runs:
        for row in csv.DictReader(runs):
            if row["value"] != "NA":
                values[f"{row['target']}/{row['scenario']}/{row['metric']}"].append(int(row["value"]))
    with open(environment_path) as environment:
        environment_data = json.load(environment)

    full_sha = git(repository_dir, "rev-parse", f"{sha}^{{commit}}")
    title, date = git(repository_dir, "show", "-s", "--format=%s%n%cI", full_sha).split("\n")
    url = f"{repository_url}/commit/{full_sha}"
    if pull_request_number is not None:
        pull_request: int | None = pull_request_number
        title = pull_request_title or title
        url = f"{repository_url}/pull/{pull_request_number}"
    else:
        match = PULL_REQUEST.search(title)
        pull_request = int(match.group(1) or match.group(2)) if match else None
    entry = {
        "commit": {"sha": full_sha, "title": title, "date": date, "url": url, "pull_request": pull_request},
        "environment": environment_data,
        # The metrics are deterministic to a fraction of a percent: the median
        # only protects against an outlier when several repetitions are run
        "results": {name: int(median(series)) for name, series in sorted(values.items())},
    }
    if pull_request_number is not None:
        entry["preview"] = True
    return entry


def open_for_writing(path: str) -> TextIO:
    """Opens a file for writing, creating its directory when missing."""
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    return open(path, "w")


def merge(history_path: str, entry_path: str, repository_url: str) -> None:
    try:
        with open(history_path) as history_file:
            history = json.load(history_file)
    except FileNotFoundError:
        history = {"repository": repository_url, "entries": []}
    with open(entry_path) as entry_file:
        entry = json.load(entry_file)

    entries = [known for known in history["entries"] if known["commit"]["sha"] != entry["commit"]["sha"]]
    entries.append(entry)
    # Committer date: the date a commit landed on the branch, for squash and
    # merge commits alike
    entries.sort(key=lambda known: known["commit"]["date"])
    history["entries"] = entries
    with open_for_writing(history_path) as history_file:
        json.dump(history, history_file, indent=1)
        history_file.write("\n")


def is_ancestor(repository_dir: str, sha: str, revision: str) -> bool:
    """Whether sha is revision or one of its ancestors; false when git does not know sha."""
    return subprocess.run(["git", "-C", repository_dir, "merge-base", "--is-ancestor", sha, revision], capture_output=True).returncode == 0


def format_change(ratio: float) -> str:
    return f"{ratio * 100:+.2f}%"


def comparison_rows(baseline: dict, entry: dict) -> list[tuple[str, str, str, int, int, float]]:
    """(scenario, target, metric, baseline value, pull request value, ratio) of every metric both measured."""
    rows = []
    for name, value in entry["results"].items():
        before = baseline["results"].get(name)
        if not before:
            continue
        target, scenario, metric = name.split("/")
        rows.append((scenario, target, metric, before, value, value / before - 1))
    order = {metric: index for index, metric in enumerate(METRIC_ORDER)}
    rows.sort(key=lambda row: (row[0], row[1], order.get(row[2], len(order)), row[2]))
    return rows


def markdown_table(rows: list[tuple[str, str, str, int, int, float]]) -> list[str]:
    lines = ["| Check | Target | Metric | develop | Pull request | Change |", "| --- | --- | --- | ---: | ---: | ---: |"]
    for scenario, target, metric, before, value, ratio in rows:
        change = format_change(ratio)
        if abs(ratio) >= SIGNIFICANT and metric not in NOISY_METRICS:
            change = f"**{change}**"
        lines.append(f"| {scenario} | {target} | {metric} | {before:,} | {value:,} | {change} |")
    return lines


def write_report(report_path: str, baseline: dict | None, entry: dict) -> None:
    lines = ["### Performance of the Linux SNMP plugin", ""]
    if baseline is None:
        lines += [
            "No measurement of `develop` to compare with: the published history has no commit the pull request is based on.",
            "",
        ]
    else:
        commit = baseline["commit"]
        pull_request = f" (#{commit['pull_request']})" if commit["pull_request"] else ""
        lines += [
            f"Compared with `develop` at [{commit['sha'][:9]}]({commit['url']}){pull_request}, the last measured commit the pull request is based on.",
            "The values are counted with Valgrind: a change of a fraction of a percent is a real change, except for `max_rss_kb`, which moves by up to 10% on its own.",
            "",
        ]
        changed = [key for key, value in entry["environment"].items() if baseline["environment"].get(key) != value]
        if changed:
            details = ", ".join(f"{key} `{baseline['environment'].get(key)}` → `{entry['environment'][key]}`" for key in changed)
            lines += [
                "> [!WARNING]",
                f"> The measurement environment changed since that commit: {details}. Part of the changes may not come from the pull request.",
                "",
            ]
        rows = comparison_rows(baseline, entry)
        significant = [row for row in rows if abs(row[5]) >= SIGNIFICANT and row[2] not in NOISY_METRICS]
        if significant:
            lines += [f"**{len(significant)} change(s) of 0.5% or more:**", "", *markdown_table(significant), ""]
        else:
            lines += ["No change of 0.5% or more.", ""]
        lines += ["<details><summary>Every value</summary>", "", *markdown_table(rows), "", "</details>", ""]
    lines.append("Download the `perf-report` artifact of this run and open its `index.html` to see the charts, the pull request being their last point.")
    with open_for_writing(report_path) as report:
        report.write("\n".join(lines) + "\n")


def compare(history_path: str, entry_path: str, repository_dir: str, base: str, page_path: str, report_path: str, preview_dir: str) -> None:
    try:
        with open(history_path) as history_file:
            history = json.load(history_file)
    except FileNotFoundError:
        history = {"repository": "", "entries": []}
    with open(entry_path) as entry_file:
        entry = json.load(entry_file)

    # The newest measured commit the pull request is based on: the commits of
    # develop measured after it are not in the pull request
    entries = history["entries"]
    baseline_index = next((index for index in range(len(entries) - 1, -1, -1) if is_ancestor(repository_dir, entries[index]["commit"]["sha"], base)), None)
    baseline = entries[baseline_index] if baseline_index is not None else None
    write_report(report_path, baseline, entry)

    preview = dict(history)
    preview["entries"] = (entries[: baseline_index + 1] if baseline_index is not None else []) + [entry]
    os.makedirs(preview_dir, exist_ok=True)
    data = json.dumps(preview, indent=1)
    with open(os.path.join(preview_dir, "data.json"), "w") as data_file:
        data_file.write(data + "\n")
    with open(page_path) as page_file:
        page = page_file.read()
    if page.count(EMBEDDED_HISTORY) != 1:
        raise SystemExit(f"{page_path}: no {EMBEDDED_HISTORY} placeholder")
    # "</" would end the script element early
    embedded = EMBEDDED_HISTORY.replace("></", ">" + data.replace("</", "<\\/") + "</")
    with open(os.path.join(preview_dir, "index.html"), "w") as preview_page:
        preview_page.write(page.replace(EMBEDDED_HISTORY, embedded))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    entry = commands.add_parser("entry", help="build the history entry of a commit")
    entry.add_argument("--runs", required=True, help="runs.csv of run.sh")
    entry.add_argument("--environment", required=True, help="environment.json of run.sh")
    entry.add_argument("--repository-dir", required=True, help="git repository of the commit")
    entry.add_argument("--repository-url", required=True, help="https://github.com/<owner>/<name>")
    entry.add_argument("--sha", required=True, help="measured commit")
    entry.add_argument("--output", required=True, help="entry file to write")
    entry.add_argument("--pull-request", type=int, help="number of the pull request the commit was built for")
    entry.add_argument("--title", help="title of that pull request")
    merge_parser = commands.add_parser("merge", help="add an entry to the history")
    merge_parser.add_argument("--history", required=True, help="data.json, created when missing")
    merge_parser.add_argument("--entry", required=True, help="entry file to add")
    merge_parser.add_argument("--repository-url", required=True, help="https://github.com/<owner>/<name>")
    compare_parser = commands.add_parser("compare", help="compare the entry of a pull request with the history")
    compare_parser.add_argument("--history", required=True, help="published data.json, possibly missing")
    compare_parser.add_argument("--entry", required=True, help="entry of the pull request")
    compare_parser.add_argument("--repository-dir", required=True, help="git repository, with the history of develop")
    compare_parser.add_argument("--base", required=True, help="commit of develop the pull request is based on")
    compare_parser.add_argument("--page", required=True, help="index.html of the performance page")
    compare_parser.add_argument("--report", required=True, help="Markdown report to write")
    compare_parser.add_argument("--preview-dir", required=True, help="where to write the preview page")
    args = parser.parse_args()

    if args.command == "entry":
        built = build_entry(args.runs, args.environment, args.repository_dir, args.sha, args.repository_url, args.pull_request, args.title)
        with open_for_writing(args.output) as output:
            json.dump(built, output, indent=1)
            output.write("\n")
    elif args.command == "merge":
        merge(args.history, args.entry, args.repository_url)
    else:
        compare(args.history, args.entry, args.repository_dir, args.base, args.page, args.report, args.preview_dir)


if __name__ == "__main__":
    main()
