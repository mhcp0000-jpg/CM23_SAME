"""Summarize per-RTL-file Verilator coverage points and zero-hit locations."""

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import json


def summarize(paths):
    hits = Counter()
    files = list(paths)
    if not files:
        raise ValueError("No Verilator coverage samples")
    for path in files:
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("C '"):
                record, count = line[3:].rsplit("' ", 1)
                hits[record] += int(count)
    modules = defaultdict(dict)
    for record, count in hits.items():
        fields = dict(item.split("\x02", 1) for item in record.split("\x01")[1:])
        name = fields["f"].replace("\\", "/")
        if not name.startswith("rtl/"):
            continue
        kind = fields["t"]
        totals = modules[name].setdefault(kind, {"hit": 0, "points": 0, "zero_hit_lines": set()})
        totals["points"] += 1
        if count:
            totals["hit"] += 1
        else:
            totals["zero_hit_lines"].add(int(fields["l"]))
    for by_kind in modules.values():
        for totals in by_kind.values():
            totals["zero_hit_lines"] = sorted(totals["zero_hit_lines"])
    return {"samples": len(files), "modules": dict(sorted(modules.items()))}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = json.dumps(summarize(sorted(args.directory.glob("*.dat"))), indent=2) + "\n"
    if args.output:
        args.output.write_text(result)
    else:
        print(result, end="")
