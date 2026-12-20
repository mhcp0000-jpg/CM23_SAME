"""Collect the recorded 16-line ASIC optimization run into a score manifest."""

import argparse
import hashlib
import json
from pathlib import Path
import re

from coverage_summary import summarize


def collect(build):
    def log(name):
        return (build / name).read_text(encoding="utf-8", errors="replace")

    def data(name):
        return json.loads(log(name))

    def check(name, passed, total=1, status="미완료"):
        return dict(name=name, passed=int(passed), total=total, status=status)

    def marker(name, filename, expected):
        return check(name, expected in log(filename))

    def proof(name, filename, successes=1):
        count = log(filename).count("SAT proof finished - no model found: SUCCESS!")
        return check(name, min(count, successes), successes, "INCONCLUSIVE" if count < successes else "PASS")

    variants = ("release16-64", "release16-256", "release16-iverilog")
    regression = {}
    for variant in variants:
        test_log = log(variant + ".log")
        regression[variant] = {
            "isa_passed": len(re.findall(r"^rv32\S+ PASS", test_log, re.M)),
            "expected_failures": re.findall(r"^(rv32\S+) XFAIL", test_log, re.M),
            "oracle_cases": sum(map(int, re.findall(r"Integer oracle \S+ \((\d+) cases\) PASS", test_log))),
            "sail_retirements": sum(map(int, re.findall(r"PASS Sail same-ELF retirement comparison: (\d+) instructions", test_log))),
            "soc_pass": "soc zero wait states PASS" in test_log,
            "pmp_pass": "pmp zero wait states PASS" in test_log,
        }
    act = {"isa": data("act-verilator-asic-262144/report.json"),
           "pmp": data("act-verilator-asic-262144-pmp/report.json")}
    isa_checks = [check(variant + " RISC-V", result["isa_passed"], 57) for variant, result in regression.items()]
    isa_checks += [check("ACT I/M/Zca/Zifencei", sum(act["isa"].values()), 74),
                   check("ACT privileged PMP", sum(act["pmp"].values()), 56)]
    differential = [check(variant + " 정수 oracle", result["oracle_cases"], 3186) for variant, result in regression.items()]
    differential += [check("Sail 64 KiB retire", regression["release16-64"]["sail_retirements"], 21102),
                     check("Sail 256 KiB retire", regression["release16-256"]["sail_retirements"], 21082),
                     check("Divider Icarus reference & latency", 10016 if "PASS divider cases=10016" in log("opt-divider-iverilog.log") else 0, 10016),
                     check("Divider Verilator reference & latency", 10016 if "PASS divider cases=10016" in log("opt-divider.log") else 0, 10016)]
    memory = [check("PMP independent natural reference", 240000 if "PASS PMP vectors=240000" in log("opt-pmp.log") else 0, 240000)]
    for seed in ("23a51234", "aff32102", "5432e1ab"):
        memory.append(check("Icarus SRAM cache " + seed, 100000 if "PASS shared memory random cycles=100000" in log("release16-shared-" + seed + ".log") else 0, 100000))
    memory.append(check("Verilator SRAM cache", 100000 if "PASS shared memory random cycles=100000" in log("release16-shared.log") else 0, 100000))

    platform = [check(variant + " SoC/PMP 지향성", int(result["soc_pass"]) + int(result["pmp_pass"]), 2)
                for variant, result in regression.items()]
    for filename, title in (("release16-platform.log", "Icarus"), ("release16-platform-cov.log", "Verilator")):
        for expected, name in (("PASS ROM boot, SRAM fetch/data, CLINT/PLIC IRQ", "boot/IRQ/fault"),
                               ("PASS hardware execute breakpoint", "trigger/watchpoint/step"),
                               ("PASS abstract machine CSR access", "abstract CSR/PMP lock"),
                               ("PASS ASIC JTAG trace wrap", "trace/SBA/errors/reset"),
                               ("PASS ASIC TAP pause", "TAP pause/bypass/busy")):
            platform.append(marker(title + " ASIC " + name, filename, expected))
    platform.extend([
        marker("RTL OpenOCD JTAG", "release16-openocd.log", "OPENOCD_DEBUG_PASS"),
        marker("RTL GDB step/PC/memory", "release16-gdb.log", "$1 = 0x80000004"),
        marker("Mapped Nangate45 gate OpenOCD", "release16-gate-openocd.log", "OPENOCD_DEBUG_PASS"),
        marker("Legacy 2-stage JTAG", "release16-legacy-debug-0.log", "PASS JTAG debug"),
        marker("Legacy 3-stage JTAG", "release16-legacy-debug-1.log", "PASS JTAG debug"),
        marker("Generic netlist, four SRAM macros", "release16-generic.log", "4   mcu_sram_macro_4096x32"),
    ])
    long_coremark = data("release16-64/coremark.json")
    platform.append(check("CoreMark 640 iterations, CRC and duration", long_coremark["status"] == 1 and long_coremark["iterations"] == 640))
    formal = [proof("Core control, counter and GPR operand bound 8", "opt-final-core-formal.log"),
              proof("16-line shared memory control bound 12", "release16-shared-formal.log"),
              proof("16-line shadow word data bound 7", "release16-data-formal7.log"),
              proof("16-line shadow word data bound 10", "release16-data-formal.log"),
              proof("CLINT/PLIC bounded properties", "opt-final-peripherals-formal.log", 2),
              proof("PMP direct match: 2x32, 8x8, word bounds", "opt-final-pmp-formal.log", 3),
              proof("PMP direct full 8-entry 32-bit SAT", "release16-pmp-full.log")]

    root = build / "release16-256"
    paths = [sample for directory in ("coverage", "act-isa-coverage", "act-pmp-coverage")
             for sample in sorted((root / directory).glob("*.dat"))]
    extras = [build / name for name in ("release16-platform.dat", "release16-shared.dat", "opt-divider.dat", "opt-pmp.dat")]
    coverage = summarize(paths + extras, source_union=True)
    instances = {"asic_isa_act": summarize(paths)}
    instances.update({path.stem: summarize([path]) for path in extras})

    def mapping(name):
        text = log(name + ".log")
        return {"delay_ps": float(re.findall(r"Delay =\s*([0-9.]+) ps", text)[-1]),
                "standard_cell_area_um2": float(re.findall(r"Chip area for module.*?: ([0-9.]+)", text)[-1])}

    mapping_names = ("timing-pmp-direct", "timing-counter", "timing-counter-byte", "timing-fetch8-synth",
                     "timing-fetch16-synth", "timing-operands-no-pmp8-synth", "timing-divfix8-synth",
                     "timing-booth8-synth", "timing-split8-synth", "timing-balance8-synth",
                     "opt-final-nangate", "opt-fetch16-synth", "opt-fetch32-synth", "release16-nangate")
    route = data("release16-ecp5-route.json")
    critical = route["critical_paths"][0]["path"]
    candidate_coremark = {str(lines): data(f"timing-fetch{lines}/coremark.json") for lines in (2, 4, 8, 16, 32, 64)}
    return {
        "configuration": dict(top="mcu_asic_top", stages=2, debug=True, fetch_lines=16, fetch_bytes=128,
                              ram_bytes=65536, rom_bytes=4096, operand_latch=True, early_control=True,
                              early_pmp=False, rom_address_register=True, pmp_entries=8),
        "upstream_revisions": {"riscv-tests": "3df703cd52d5f0d8224e3c50bf03c6cb70efff98",
                               "riscv-arch-test": "6e8a45123f14cebfb3df151a0e7b849b4389b33b",
                               "coremark": "f6eafef0b8cefea82b3e6fc07535131792e5d1c5",
                               "sail-riscv": "e5acebb04ff573e93203596486b831a5974117c3"},
        "tools": {"Verilator": "5.050", "Icarus": "12.0 devel", "GCC": "xPack 15.2.0",
                  "Yosys": "0.69+77", "Sail": "0.16 RV32", "Liberty": "Nangate45 typical"},
        "rtl_sha256_normalized_lf": {path.as_posix(): hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest()
                                     for path in sorted(Path("rtl").glob("*.sv"))},
        "checks": dict(isa_act=isa_checks, differential=differential, memory_pmp=memory,
                       platform_debug=platform, formal=formal),
        "regression": regression,
        "act_cases": act,
        "coverage_source_union": coverage,
        "coverage_instance_profiles": instances,
        "coremark": {"capacity_sweep": candidate_coremark, "final_32_iterations": data("release16-coremark-32.json"),
                     "final_640_iterations": long_coremark, "previous_coremark_per_mhz": 2.4288574373777934},
        "nangate45": {"abc_target_ps": 2500, "sram_blackboxes": 4,
                      "liberty_sha256": hashlib.sha256((build / "nangate45.lib").read_bytes()).hexdigest(),
                      "mapping_comparison": {name: mapping(name) for name in mapping_names}},
        "ecp5_route": {"fmax": route["fmax"], "utilization": route["utilization"],
                       "critical_path_start": critical[0]["from"], "critical_path_end": critical[-1]["to"],
                       "critical_path_ns": sum(step["delay"] for step in critical)},
        "limitations": ["Selected ACT content requires 256 KiB test SRAM", "Legacy unaligned data test XFAIL",
                        "Public ABC delay excludes SRAM Liberty and physical STA", "Actual TRACE32/PDK sign-off pending"],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--output", type=Path, default=Path("docs/evidence/optimization_2p5ns.json"))
    args = parser.parse_args()
    report = collect(args.build)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
