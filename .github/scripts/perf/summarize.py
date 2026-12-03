"""Summarize runs.csv: min, max and spread per target, scenario and metric.

Usage: summarize.py <runs.csv> <summary.txt>
"""

import csv
import sys
from collections import defaultdict


def main(runs_path: str, summary_path: str) -> None:
    values: dict[tuple[str, str, str], list[int]] = defaultdict(list)
    with open(runs_path, newline="") as runs:
        for row in csv.DictReader(runs):
            if row["value"] != "NA":
                values[(row["target"], row["scenario"], row["metric"])].append(int(row["value"]))

    lines = [f"{'target':<14} {'scenario':<19} {'metric':<18} {'min':>14} {'max':>14} {'spread':>8}"]
    for (target, scenario, metric), series in sorted(values.items()):
        low, high = min(series), max(series)
        spread = (high - low) / low * 100 if low else 0.0
        lines.append(f"{target:<14} {scenario:<19} {metric:<18} {low:>14,} {high:>14,} {spread:>7.2f}%")

    with open(summary_path, "w") as summary:
        summary.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main(*sys.argv[1:3])
