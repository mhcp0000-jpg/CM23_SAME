"""Run selected upstream ACT tests with Sail-generated signatures on the SoC."""

import argparse
import ast
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from regress import BUILD_ROOT, ROOT, command, host_symbol, simulate

SUITES = ("I", "M", "Zca", "Zifencei")
PRIVILEGED = {
    "PMPSm": ("PMPSm_grain_check-00", "PMPSm_pmpaddr_upper-00", "PMPSm_cfg_A_all-00",
              "PMPSm_cfg_L_modify_off-00", "PMPSm_cfg_L_modify_tor-00",
              "PMPSm_cfg_L_modify_napot-00", "PMPSm_priority-00"),
    "PMPU": ("PMPU_csr_access-00", "PMPU_cfg_A_off-00", "PMPU_mprv_check-01-00",
             "PMPU_mprv_check-02-00", "PMPU_na4_legal_lxwr-00"),
    "PMPZca": ("PMPZca_aligned_na4-00", "PMPZca_aligned_napot-00", "PMPZca_aligned_tor-00"),
}
DUT_CONFIG = """\
#define UDB_MXLEN 32
#define UDB_NUM_PMP_ENTRIES 16
#define UDB_NUM_USABLE_PMP_ENTRIES 8
#define UDB_PMP_TOR_SUPPORTED
#define UDB_PMP_NAPOT_SUPPORTED
#define UDB_PMP_NA4_SUPPORTED
#define UDB_PMP_GRANULARITY 2
#define U_SUPPORTED
#define I_SUPPORTED
#define M_SUPPORTED
#define ZCA_SUPPORTED
"""
DUT_MACROS = """\
#include "rvmodel_macros_upstream.h"
#undef RVMODEL_IO_WRITE_STR
#define RVMODEL_IO_WRITE_STR(_R1, _R2, _R3, _STR_PTR)
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch-test", type=Path, required=True)
    parser.add_argument("--sail", type=Path, required=True)
    parser.add_argument("--sail-config", type=Path, required=True)
    for tool in ("gcc", "nm"):
        parser.add_argument(f"--{tool}", default=os.environ.get(tool.upper(), f"riscv-none-elf-{tool}"))
    parser.add_argument("--sim", choices=("verilator", "iverilog"), default="verilator")
    parser.add_argument("--coverage-dir", type=Path, help="save samples from an instrumented Verilator model")
    parser.add_argument("--model-dir", type=Path, help="use a previously built SoC simulator directory")
    parser.add_argument("--asic", action="store_true", help="label real ASIC shared-bus regression artifacts")
    parser.add_argument("--ram-bytes", type=int, choices=(65536, 262144), default=262144)
    parser.add_argument("--vvp", default=os.environ.get("VVP", "vvp"))
    parser.add_argument("--sram1", action="store_true", help="enable the testbench one-cycle SRAM model")
    parser.add_argument("--waitstates", action="store_true")
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--pmp", action="store_true", help="run applicable ACT privilege/PMP tests")
    parser.add_argument("--pmp-smoke", action="store_true", help="limit --pmp to the directed smoke subset")
    parser.add_argument("--case", help="run one ACT test stem")
    args = parser.parse_args()
    if args.asic and (not args.model_dir or args.waitstates):
        parser.error("--asic requires the matching ASIC model directory and real SRAM timing")
    args.sail = args.sail.resolve()
    args.sail_config = args.sail_config.resolve()
    if args.coverage_dir:
        if args.sim != "verilator":
            parser.error("--coverage-dir requires --sim verilator")
        (ROOT / args.coverage_dir).mkdir(parents=True, exist_ok=True)
    args.sim_timeout = 120
    args.binary_dir = args.model_dir or Path("build") / f"{args.sim}-soc-model"
    vendor = args.arch_test.resolve()
    upstream_config = vendor / "config" / "sail" / "sail-rv64-max"
    build = BUILD_ROOT / f"act-{args.sim}{'-asic-' + str(args.ram_bytes) if args.asic else ''}{'-pmp' if args.pmp else ''}{'-waitstates' if args.waitstates else ''}"
    build.mkdir(parents=True, exist_ok=True)
    if args.pmp:
        profile = args.sail_config.read_text(encoding="utf-8")
        profile = re.sub(r'("physaddr_bits":\s*)\d+', r"\g<1>32", profile)
        profile = re.sub(r'("usable_count":\s*)\d+', r"\g<1>8", profile)
        args.sail_config = build / "sail-pmp-rv32.json"
        args.sail_config.write_text(profile, encoding="utf-8")
    relative = build.relative_to(ROOT)
    env = vendor / "tests" / "env"
    sys.path.insert(0, str(vendor / "framework" / "src" / "act"))
    from sig_modify import process_signature_file

    (build / "rvtest_config.h").write_text(DUT_CONFIG)
    (build / "rvmodel_macros.h").write_text(DUT_MACROS)
    (build / "rvmodel_macros_upstream.h").write_bytes((upstream_config / "rvmodel_macros.h").read_bytes())
    link = (upstream_config / "link.ld").read_text()
    link = link.replace("RAM_LENGTH = 0x80000000", f"RAM_LENGTH = {args.ram_bytes:#x}")
    link = link.replace("STACK_SIZE = 0x20000", "STACK_SIZE = 0x1000" if args.ram_bytes == 65536 else "STACK_SIZE = 0x4000")
    (build / "link.ld").write_text(link)

    def run(source):
        name = source.stem
        sig_elf = relative / f"{name}.sig.elf"
        sig = relative / f"{name}.sig"
        final_elf = relative / f"{name}.elf"
        text = source.read_text().replace("${XLEN}", "32")
        metadata = re.search(r"^# MARCH: (rv32[0-9a-z_]+)\s*$", text, re.M)
        if not metadata:
            raise ValueError(f"{source}: missing RV32 MARCH metadata")
        common = [
            args.gcc, f"-march={metadata[1]}", "-mabi=ilp32", "-mcmodel=medany",
            "-nostdlib", "-T", relative / "link.ld", "-I", relative, "-I", env,
            "-DXLEN=32", "-DTEST_FLEN=0", f'-DTEST_FILE="{source.name}"', source,
        ]
        log = []
        try:
            log.append(command([
                *common, "-DSIGNATURE", "-DSAIL_CLINT_BASE_ADDRESS=0x02000000",
                "-DSAIL_SIMPLE_INTERRUPT_GENERATOR_BASE_ADDRESS=0x0c000000", "-o", sig_elf,
            ]))
            output = command([
                args.sail, "--config", args.sail_config, "--inst-limit", "1000000",
                "--test-signature", sig, "--signature-granularity", "4", sig_elf,
            ])
            log.append(output)
            if "PASS Sail HTIF" not in output:
                raise ValueError("Sail did not report HTIF success")
            process_signature_file(ROOT / sig, 32)
            log.append(command([
                *common, "-DRVTEST_SELFCHECK", f'-DSIGNATURE_FILE="{name}.results"', "-o", final_elf,
            ]))
            elf = ROOT / final_elf
            log.append(simulate(args, elf, wait=args.waitstates, tohost=host_symbol(args, elf)))
            passed = True
        except (subprocess.SubprocessError, ValueError, RuntimeError) as error:
            log.append(str(error))
            if output := getattr(error, "output", None):
                log.append(output.decode(errors="replace") if isinstance(output, bytes) else output)
            passed = False
        (build / f"{name}.log").write_text("\n".join(log))
        print("PASS" if passed else "FAIL", name, flush=True)
        return name, passed

    if args.pmp:
        cases = []
        for suite, smoke_cases in PRIVILEGED.items():
            for source in sorted((vendor / "tests" / "priv" / suite).glob("*.S")):
                metadata = source.read_text().split("##### END_TEST_CONFIG #####", 1)[0]
                match = re.search(r"^# REQUIRED_EXTENSIONS:\s*(.+)$", metadata, re.M)
                extensions = set(ast.literal_eval(match[1])) if match else set()
                if not extensions <= {"I", "Sm", "U", "Zca"} or re.search(r"^#\s+MXLEN:\s*64$", metadata, re.M):
                    continue
                if not args.pmp_smoke or source.stem in smoke_cases:
                    cases.append(source)
    else:
        cases = sorted(source for suite in SUITES for source in (vendor / "tests" / "rv32i" / suite).glob("*.S"))
    if args.case:
        cases = [source for source in cases if source.stem == args.case]
    if not cases:
        parser.error("No matching upstream ACT tests")
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        report = dict(pool.map(run, cases))
    (build / ("report.json" if not args.case else f"{args.case}.json")).write_text(json.dumps(report, indent=2) + "\n")
    print(f"ACT content: {sum(report.values())}/{len(report)} passed")
    return 0 if all(report.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
