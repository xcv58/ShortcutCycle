#!/usr/bin/env python3
import json
from pathlib import Path
import sys


def main(coverage_path, lcov_path):
    models = Path(__file__).resolve().parents[1] / "ShortcutCycle/ShortcutCycle/Models"
    files = json.loads(coverage_path.read_text())["data"][0]["files"]
    covered = total = 0
    print("## ShortcutCycleCore line coverage\n")
    print("| File | Coverage |\n|------|----------|")
    for file in sorted(files, key=lambda entry: entry["filename"]):
        path = Path(file["filename"]).resolve()
        if not path.is_relative_to(models):
            continue
        lines = file["summary"]["lines"]
        covered += lines["covered"]
        total += lines["count"]
        print(f"| {path.relative_to(models)} | {lines['percent']:.1f}% |")

    # LCOV records end with this marker. Keep all fields of each Core record.
    records = lcov_path.read_text().split("end_of_record\n")
    core_records = [
        record + "end_of_record\n"
        for record in records
        if any(line.startswith("SF:") and Path(line[3:]).resolve().is_relative_to(models)
               for line in record.splitlines())
    ]
    if total == 0 or not core_records:
        sys.exit("No executable ShortcutCycleCore lines found in coverage data")
    lcov_path.write_text("".join(core_records))
    print(f"| **Total** | **{100 * covered / total:.1f}%** ({covered}/{total} lines) |")
    if covered != total:
        sys.exit("ShortcutCycleCore requires 100% line coverage")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
