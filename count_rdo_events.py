#!/usr/bin/env python3

import argparse
import sys
from pathlib import Path
from typing import List, Tuple


def load_paths(args: argparse.Namespace) -> List[str]:
    paths = []  # type: List[str]

    if args.from_list is not None:
        with args.from_list.open("r", encoding="utf-8") as handle:
            for raw_line in handle:
                path = raw_line.strip()
                if not path or path.startswith("#"):
                    continue
                paths.append(path)

    paths.extend(args.paths)
    return paths


def count_events(path: str) -> int:
    try:
        import ROOT  # type: ignore
    except ImportError as exc:
        raise RuntimeError(
            "PyROOT is not available. Source the Athena or ROOT environment before counting RDO events."
        ) from exc

    root_file = ROOT.TFile.Open(path)
    if not root_file or root_file.IsZombie():
        raise RuntimeError(f"Failed to open ROOT file: {path}")

    try:
        collection_tree = root_file.Get("CollectionTree")
        if not collection_tree:
            raise RuntimeError(f"CollectionTree was not found in: {path}")
        return int(collection_tree.GetEntries())
    finally:
        root_file.Close()


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Report the number of events stored in one or more RDO ROOT files."
    )
    parser.add_argument("paths", nargs="*", help="RDO ROOT files to inspect")
    parser.add_argument(
        "--from-list",
        type=Path,
        help="Text file containing one RDO ROOT path per line",
    )
    parser.add_argument(
        "--total-only",
        action="store_true",
        help="Print only the summed event count",
    )
    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    paths = load_paths(args)

    if not paths:
        parser.error("Provide at least one RDO file path or use --from-list.")

    total_events = 0
    rows = []  # type: List[Tuple[str, int]]

    for path in paths:
        event_count = count_events(path)
        total_events += event_count
        rows.append((path, event_count))

    if args.total_only:
        print(total_events)
        return 0

    for path, event_count in rows:
        print(f"{path}\t{event_count}")

    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # pragma: no cover - CLI failure path
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(1)