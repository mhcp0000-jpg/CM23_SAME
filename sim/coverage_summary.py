"""Summarize per-RTL-file Verilator coverage points and zero-hit locations."""

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import json


def summarize(paths, *, source_union=False):
    hits = Counter()
    point_keys = {}
    files = list(paths)
    if not files:
        raise ValueError("No Verilator coverage samples")
    for path in files:
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("C '"):
                record, count = line[3:].rsplit("' ", 1)
                if record not in point_keys:
                    fields = dict(item.split("\x02", 1) for item in record.split("\x01")[1:])
                    fields["f"] = fields["f"].replace("\\", "/")
                    if source_union:
                        # Collapse the same source point across testbench
                        # hierarchies and parameterized instances. Raw instance
                        # coverage remains available in the default mode.
                        fields.pop("h", None)
                        fields.pop("page", None)
                    point_keys[record] = tuple(sorted(fields.items()))
                hits[point_keys[record]] += int(count)
    modules = defaultdict(dict)
    for record, count in hits.items():
        fields = dict(record)
        name = fields["f"]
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
    return {"samples": len(files), "source_union": source_union,
            "modules": dict(sorted(modules.items()))}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+", help="coverage files or directories")
    parser.add_argument("--source-union", action="store_true", help="merge matching source points across testbenches")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    paths = [sample for path in args.paths for sample in (sorted(path.glob("*.dat")) if path.is_dir() else [path])]
    result = json.dumps(summarize(paths, source_union=args.source_union), indent=2) + "\n"
    if args.output:
        args.output.write_text(result)
    else:
        print(result, end="")
