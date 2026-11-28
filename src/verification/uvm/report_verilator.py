#!/usr/bin/env python3
"""Summarize native Verilator DUT coverage and list uncovered points."""
from __future__ import annotations

import argparse
import csv
from collections import Counter, defaultdict
from pathlib import Path


KINDS = ("line", "branch", "expr", "toggle")
SOURCE_ROOT = Path(__file__).resolve().parents[2]


def read_points(coverage: Path, source_root: Path):
    with coverage.open() as stream:
        if stream.readline().strip() != "# SystemC::Coverage-3":
            raise ValueError(f"{coverage} is not a native Coverage-3 database")
        sources = {}
        for row in stream:
            if not row.startswith("C '"):
                continue
            attributes, count = row[3:].rsplit("' ", 1)
            point = dict(field.split("\x02", 1) for field in attributes[1:].split("\x01"))
            name = point["f"]
            if name not in sources:
                source = (source_root / name).resolve()
                relative = source.relative_to(source_root) if source.is_relative_to(source_root) else None
                sources[name] = relative if relative and relative.parts[0] != "verification" else None
            source = sources[name]
            if source and source.suffix in (".sv", ".svh") and point["t"] in KINDS:
                yield source, point, int(count)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", type=Path, help="merged coverage.dat for a single RTL revision")
    parser.add_argument("--source-root", type=Path, default=SOURCE_ROOT,
                        help="directory from which Verilator resolved relative RTL filenames")
    parser.add_argument("--gaps", type=Path, required=True)
    args = parser.parse_args()

    total, hit = Counter(), Counter()
    file_totals = defaultdict(Counter)
    file_hits = defaultdict(Counter)
    with args.gaps.open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(("file", "line", "column", "type", "description", "instance", "page"))
        for source, point, count in read_points(args.database, args.source_root.resolve()):
            kind = point["t"]
            total[kind] += 1
            file_totals[source][kind] += 1
            if count > 0:
                hit[kind] += 1
                file_hits[source][kind] += 1
            else:
                writer.writerow((source, point["l"], point.get("n", ""), kind,
                                 point.get("o", ""), point.get("h", ""), point.get("page", "")))
    if not total:
        parser.error("database contains no DUT coverage points under the given source root")

    print(f"{'Scope':<38}" + "".join(f"{kind:>16}" for kind in KINDS))
    for label, covered, measured in [("DUT", hit, total), *(
            (str(source), file_hits[source], file_totals[source]) for source in sorted(file_totals))]:
        print(f"{label:<38}" + "".join(f"{f'{covered[kind]}/{measured[kind]}':>16}" for kind in KINDS))


if __name__ == "__main__":
    main()
