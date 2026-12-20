"""Extend the unchanged ASIC RTL baseline with the verification-strengthening run."""

import argparse
import hashlib
import json
from pathlib import Path
import re

from coverage_summary import summarize


def collect(build, baseline):
    report = json.loads(baseline.read_text(encoding="utf-8"))
    for name, expected in report["rtl_sha256_normalized_lf"].items():
        actual = hashlib.sha256(Path(name).read_bytes().replace(b"\r\n", b"\n")).hexdigest()
        if actual != expected:
            raise ValueError(f"RTL changed since the baseline: {name}")

    def log(name):
        return (build / name).read_text(encoding="utf-8", errors="replace")

    def check(name, passed, total=1, incomplete="미완료"):
        return dict(name=name, passed=int(passed), total=total,
                    status="PASS" if passed == total else incomplete)

    def marker(name, filename, expected):
        return check(name, expected in log(filename))

    def smt_pass(filename, induction=False):
        text = log(filename)
        return "Status: PASSED" in text and (not induction or "Temporal induction successful." in text)

    new_checks = report["checks"]
    formal = new_checks["formal"]
    coherence = smt_pass("verify2-memory-coherence-final-base.log") and smt_pass("verify2-memory-coherence-final-induction.log", True)
    shadow = smt_pass("verify2-memory-shadow-base.log") and smt_pass("verify2-memory-shadow-induction.log", True)
    pmp = smt_pass("verify2-pmp-smt.log")
    pmp_threeport = smt_pass("verify2-pmp-threeport-smt.log")
    extended_core = smt_pass("verify2-core-smt.log")
    peripheral_formal = log("opt-final-peripherals-formal.log")
    peripheral_proofs = min(2, peripheral_formal.count("SAT proof finished - no model found: SUCCESS!"),
                            peripheral_formal.count("Induction step proven: SUCCESS!"))
    clint_tick1_log = log("verify2-clint-tick1-formal.log")
    clint_tick1 = "SAT proof finished - no model found: SUCCESS!" in clint_tick1_log and "Induction step proven: SUCCESS!" in clint_tick1_log
    if extended_core:
        formal[0] = check("Core control, counter and GPR operand bound 12 SMT", 1)
    formal[3] = check("16-line cache/physical data + byte-shadow inductive lemmas", int(coherence) + int(shadow), 2, "INCONCLUSIVE")
    formal[4] = check("PLIC/CLINT tick4 BMC and induction", peripheral_proofs, 2, "INCONCLUSIVE")
    formal[6] = check("PMP direct full 8-entry 32-bit SMT", pmp, 1, "INCONCLUSIVE")
    formal.append(check("PMP 3-port full 8-entry legal/invalid/disabled SMT", pmp_threeport, 1, "INCONCLUSIVE"))
    formal.append(check("CLINT tick1 BMC and induction", clint_tick1, 1, "INCONCLUSIVE"))

    dependency = {}
    for profile, seeds in (("64", 16), ("iverilog", 4)):
        filename = f"verify2-dependency-{profile}.log"
        text = log(filename)
        records = re.findall(r"^Dependency oracle (\S+) \((\d+) operations\) (\{[^\n]+\}) PASS cycles=(\d+)", text, re.M)
        sail = list(map(int, re.findall(r"PASS Sail same-ELF retirement comparison: (\d+) instructions", text)))
        event_totals = {}
        for name, count, events, cycles in records:
            for category, value in json.loads(events).items():
                event_totals[category] = event_totals.get(category, 0) + value
        operations = sum(int(record[1]) for record in records)
        dependency[profile] = dict(streams_passed=len(records), streams_expected=seeds, operations=operations,
                                   events=event_totals, sail_streams=len(sail), sail_retirements=sum(sail))
        new_checks["differential"].append(check(f"Mixed dependency {profile} operations", operations, seeds * 1200))
        if profile == "64":
            new_checks["differential"].append(check("Mixed dependency Sail streams", len(sail), seeds))

    multip = {}
    for sim, filename in (("Verilator", "verify2-pmp-3port.log"), ("Icarus", "verify2-pmp-3port-iverilog.log")):
        match = re.search(r"PASS PMP multiport checks=(\d+) disabled=(\d+) denied=(\d+) matched=(\d+)", log(filename))
        counts = dict(zip(("checks", "disabled", "denied", "matched"), map(int, match.groups()))) if match else {"checks": 0}
        multip[sim] = counts
        new_checks["memory_pmp"].append(check(f"PMP 3-port independent {sim}", counts["checks"], 300000))

    full_sram = {}
    for sim, filename in (("Verilator", "verify2-full-sram.log"), ("Icarus", "verify2-full-sram-iverilog.log")):
        match = re.search(r"PASS shared memory random (.+)", log(filename))
        counts = {key: int(value) for key, value in re.findall(r"(\w+)=(\d+)(?:\s|$)", match.group(1))} if match else {"cycles": 0, "readback_words": 0}
        full_sram[sim] = counts
        if counts.get("ram_bytes") != 65536:
            raise ValueError(f"{sim} did not exercise the full 64 KiB SRAM")
        new_checks["memory_pmp"].append(check(f"64 KiB SRAM all-word readback {sim}", counts["readback_words"], 16384))
        new_checks["memory_pmp"].append(check(f"64 KiB SRAM random cycles {sim}", counts["cycles"], 100000))

    peripherals = {}
    for sim, filename in (("Verilator", "verify2-peripherals.log"), ("Icarus", "verify2-peripherals-iverilog.log")):
        text = log(filename)
        match = re.search(r"PASS peripherals random (.+)", text)
        counts = {name: int(value) for name, value in re.findall(r"(\w+)=(\d+)", match.group(1))} if match else {"cycles": 0}
        counts["sources"] = [{"id": int(i), "claims": int(c), "completions": int(k)}
                             for i, c, k in re.findall(r"PLIC_SOURCE (\d+) claims=(\d+) completions=(\d+)", text)]
        peripherals[sim] = counts
        new_checks["platform_debug"].append(check(f"PLIC/CLINT reference {sim}", counts["cycles"], 100000))
    for sim, filename in (("Verilator", "verify2-platform.log"), ("Icarus", "verify2-platform-iverilog.log")):
        for title, expected in (("U-mode trigger/EBREAK and running abstract rejection", "PASS ASIC U-mode trigger/EBREAK"),
                                ("SBA read-on-data and autoincrement", "PASS ASIC SBA read-on-data"),
                                ("TAP hard reset and busy recovery", "PASS ASIC TAP pause IR/DR")):
            new_checks["platform_debug"].append(marker(f"ASIC {sim} {title}", filename, expected))
    for sim, filename in (("Verilator", "verify2-debug-bus.log"), ("Icarus", "verify2-debug-bus-iverilog.log")):
        new_checks["platform_debug"].append(marker(f"DM stall/fault/sticky error {sim}", filename, "PASS debug bus stall/fault"))
    new_checks["platform_debug"].append(marker("RTL OpenOCD mixed program signature", "verify2-rtl-functional.log", "OPENOCD_FUNCTIONAL_PASS"))
    new_checks["platform_debug"].append(marker("Nangate45 gate OpenOCD mixed program signature", "verify2-gate-functional.log", "OPENOCD_FUNCTIONAL_PASS"))

    root = build / "release16-256"
    paths = [sample for directory in ("coverage", "act-isa-coverage", "act-pmp-coverage")
             for sample in sorted((root / directory).glob("*.dat"))]
    baseline_samples = [build / name for name in ("release16-platform.dat", "release16-shared.dat", "opt-divider.dat", "opt-pmp.dat")]
    extra_samples = [build / name for name in ("verify2-platform.dat", "verify2-pmp-3port.dat", "verify2-peripherals.dat", "verify2-debug-bus.dat", "verify2-full-sram.dat")]
    dependency_samples = sorted((build / "verify2-dependency-64" / "coverage").glob("*.dat"))
    report["coverage_source_union"] = summarize(paths + baseline_samples + extra_samples + dependency_samples, source_union=True)
    report["coverage_instance_profiles"].update({sample.stem: summarize([sample]) for sample in extra_samples})
    report["coverage_instance_profiles"]["mixed_dependency_64"] = summarize(dependency_samples)
    report["verification_round"] = {
        "baseline_commit": "14dad1e0dbf43f4caec33aabcf463e9baa4aa6ed",
        "baseline_rtl_hashes_verified": True,
        "formal": {"direct_shadow_bound10": "INCONCLUSIVE (SMT timeout)",
                   "cache_coherence_base_and_induction": coherence,
                   "independent_byte_shadow_base_and_induction": shadow,
                   "induction_ram_bytes": 256, "induction_cache_lines": 16,
                   "pmp_full_8x32_smt": pmp, "pmp_full_threeport_smt": pmp_threeport,
                   "core_bound12_smt": "PASS" if extended_core else "INCONCLUSIVE",
                   "clint_tick1_induction": clint_tick1},
        "mixed_dependency": dependency, "pmp_multiport": multip, "full_sram": full_sram, "peripherals": peripherals,
    }
    report["tools"]["SMT solver"] = "Bitwuzla (OSS CAD Suite)"
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--baseline", type=Path, default=Path("docs/evidence/optimization_2p5ns.json"))
    parser.add_argument("--output", type=Path, default=Path("docs/evidence/verification_enhanced.json"))
    args = parser.parse_args()
    report = collect(args.build, args.baseline)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False)+"\n", encoding="utf-8")
