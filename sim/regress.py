"""Build firmware, load ELF segments, and run reproducible MCU regressions."""

import argparse
import csv
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD_ROOT = ROOT / "build"
BASE = 0x80000000
sys.path.insert(0, str(ROOT / "tests"))
from oracle import generate
from dependency_oracle import generate as generate_dependencies


def command(args, *, timeout=240):
    return subprocess.check_output(
        [str(arg) for arg in args], cwd=ROOT, text=True,
        stderr=subprocess.STDOUT, timeout=timeout,
    )


def load_elf(elf, ram_bytes=0x40000):
    """Emit sparse little-endian words, including PT_LOAD zero fill."""
    data = elf.read_bytes()
    if data[:7] != b"\x7fELF\x01\x01\x01":
        raise ValueError(f"Expected a little-endian ELF32 image: {elf}")
    entry, phoff = struct.unpack_from("<II", data, 24)
    if entry != BASE:
        raise ValueError(f"Entry {entry:#x} differs from RESET_PC")
    phsize, phcount = struct.unpack_from("<HH", data, 42)
    words = {}
    for index in range(phcount):
        kind, offset, _, addr, size, memsize, _, _ = struct.unpack_from(
            "<8I", data, phoff + index * phsize
        )
        if kind != 1 or memsize == 0:
            continue
        if not BASE <= addr <= addr + memsize <= BASE + ram_bytes or size > memsize:
            raise ValueError(f"Segment outside simulation RAM: {addr:#x}+{memsize:#x}")
        if offset + size > len(data):
            raise ValueError("Truncated load segment")
        for byte_offset in range(memsize):
            word, lane = divmod(addr - BASE + byte_offset, 4)
            value = data[offset + byte_offset] if byte_offset < size else 0
            words.setdefault(word, bytearray(4))[lane] = value
    image = elf.with_suffix(".hex")
    with image.open("w") as output:
        previous = -2
        for address in sorted(words):
            if address != previous + 1:
                output.write(f"@{address:x}\n")
            output.write(words[address][::-1].hex() + "\n")
            previous = address
    return image


def build_firmware(args, name, sources, extra=()):
    elf = BUILD / f"{name}.elf"
    linker = "sw/link.ld"
    defines = []
    if args.asic:
        half = args.ram_bytes // 2
        linker = BUILD / "asic-link.ld"
        source = (ROOT / "sw/link.ld").read_text()
        source = source.replace("LENGTH = 128K", f"LENGTH = {half}", 1)
        source = source.replace(f"LENGTH = {half}", f"LENGTH = {half - 256}", 1)
        source = source.replace("ORIGIN = 0x80020000, LENGTH = 128K",
                                f"ORIGIN = 0x{BASE+half:08x}, LENGTH = {half}")
        linker.write_text(source)
        defines = [f"-DHOSTIF_BASE_ADDR=0x{BASE+half-256:08x}",
                   f"-DPMP_TEST_BASE=0x{BASE+half:08x}"]
    command([
        args.gcc, "-march=rv32imc_zicsr_zifencei", "-mabi=ilp32",
        "-mcmodel=medany", "-msmall-data-limit=0", "-nostartfiles", "-nostdlib",
        "-Wl,--build-id=none", "-T", linker,
        *defines, *extra, *sources, "-lgcc", "-o", elf.relative_to(ROOT),
    ])
    return elf


def simulate(args, elf, *, wait=False, tohost=None, trace=False, sram_fault=False, limit=2_000_000):
    image = load_elf(elf, getattr(args, "ram_bytes", 0x40000))
    extra = [f"+image={image.relative_to(ROOT).as_posix()}", f"+max={limit}"]
    if wait:
        extra.append("+waitstates")
    if getattr(args, "sram1", False):
        extra.append("+sram1")
    if sram_fault:
        extra.append("+sram-fault")
    if args.coverage_dir:
        suffix = "wait" if wait else "zero"
        data = args.coverage_dir / f"{elf.stem}-{suffix}.dat"
        extra.append(f"+verilator+coverage+file+{data.as_posix()}")
    if tohost:
        extra.append(f"+tohost={tohost}")
    if trace:
        extra.append(f"+trace={elf.with_suffix('.trace').relative_to(ROOT).as_posix()}")
    if args.sim == "iverilog":
        runner = [args.vvp, args.binary_dir / "mcu.vvp"]
    else:
        suffix = ".exe" if os.name == "nt" else ""
        runner = [args.binary_dir / f"Vmcu_tb{suffix}"]
    result = command([*runner, *extra], timeout=args.sim_timeout)
    if "PASS cycles=" not in result:
        raise RuntimeError(result)
    return result


def host_symbol(args, elf):
    symbols = command([args.nm, elf.relative_to(ROOT)])
    match = re.search(r"^([\da-fA-F]+) \S tohost$", symbols, re.MULTILINE)
    if not match:
        raise ValueError(f"Missing tohost symbol in {elf}")
    return match[1]


def compare_sail(args, elf):
    ref_trace = elf.with_suffix(".sail.csv").relative_to(ROOT)
    result = command([
        args.sail, "--config", args.sail_config.resolve(), "--commit-csv", ref_trace,
        "--inst-limit", 200000, elf.relative_to(ROOT),
    ])
    if "PASS Sail HTIF" not in result:
        raise RuntimeError(result)
    with (ROOT / ref_trace).open(newline="") as source:
        rows = list(csv.DictReader(source))
        if any(int(row["trap"]) or int(row["rd_fp"]) for row in rows):
            raise ValueError("Unexpected Sail trap or floating-point write")
        reference = [
            (
                int(row["pc"], 16), int(row["instruction"], 16),
                int(row["rd"]) if int(row["rd_write"]) else 0,
                int(row["wdata"], 16) & 0xffff_ffff if int(row["rd_write"]) else 0,
            )
            for row in rows

        ]
    rtl = [
        tuple(int(field, 16) for field in line.split())
        for line in elf.with_suffix(".trace").read_text().splitlines()
    ]
    if not len(rtl) <= len(reference) <= len(rtl) + 1:
        raise ValueError(f"Trace length differs: RTL {len(rtl)}, Sail {len(reference)}")
    if len(reference) > len(rtl) and reference[-1] != (rtl[-1][0] + 2, 0x00042223, 0, 0):
        raise ValueError("Unexpected instruction after RTL tohost completion")
    for index, (actual, expected) in enumerate(zip(rtl, reference), start=1):
        if actual != expected:
            raise ValueError(f"Retirement {index}: RTL {actual} != Sail {expected}")
    print(f"PASS Sail same-ELF retirement comparison: {len(rtl)} instructions", flush=True)
    return len(rtl)


def upstream(args, *, wait=False):
    vendor = args.riscv_tests.resolve()
    report = {}
    for suite in ("rv32ui", "rv32um", "rv32uc", "rv32mi"):
        folder = vendor / "isa" / suite
        makefrag = (folder / "Makefrag").read_text()
        selected = makefrag.split(f"{suite}_sc_tests =", 1)[1].split("\n\n", 1)[0]
        names = selected.replace(chr(92), "").split()
        if suite == "rv32mi":
            names = ["illegal", "shamt", "lw-misaligned", "lh-misaligned", "sw-misaligned", "sh-misaligned", "pmpaddr"]
        for name in names:
            case = f"{suite}-{name}"
            trace = BUILD / f"{case}.trace"
            trace.unlink(missing_ok=True)
            try:
                elf = build_firmware(args, case, [folder / f"{name}.S"], [
                    "-I", vendor / "env" / "p", "-I", vendor / "isa" / "macros" / "scalar",
                ])
                tohost = host_symbol(args, elf)
                text = simulate(args, elf, wait=wait, tohost=tohost, trace=case == "rv32ui-ma_data")
                report[case] = re.search(r"PASS cycles=\d+", text)[0]
            except subprocess.CalledProcessError as error:
                # This legacy test requires transparent unaligned accesses.
                # Confirm the expected failure came from the aligned-only EEI.
                if (
                    case == "rv32ui-ma_data" and trace.exists()
                    and "tohost failure" in error.output
                    and re.search(r"^trap [0-9a-f]+ 0000000[46]$", trace.read_text(), re.M)
                ):
                    report[case] = "XFAIL: legacy test requires unaligned data support"
                else:
                    report[case] = error.output
            print(case, report[case].splitlines()[0], flush=True)
    report_name = "riscv-tests-waitstates.json" if wait else "riscv-tests.json"
    (BUILD / report_name).write_text(json.dumps(report, indent=2) + "\n")
    return all(text.startswith(("PASS", "XFAIL")) for text in report.values())


def coremark(args):
    source = args.coremark.resolve()
    sources = [source / file for file in (
        "core_list_join.c", "core_main.c", "core_matrix.c", "core_state.c", "core_util.c",
    )]
    flags = [args.optimize, "-fno-builtin", "-ffreestanding",
             "-DPERFORMANCE_RUN=1", f"-DITERATIONS={args.iterations}",
             f"-DCOREMARK_CLOCK_HZ={args.coremark_clock_hz}ull",
             f'-DFLAGS_STR="{args.optimize} rv32imc_zicsr_zifencei ilp32"',
             "-Isw/coremark", "-I", source]
    elf = build_firmware(args, "coremark", ["sw/start.S", "sw/coremark/core_portme.c", *sources], flags)
    result = simulate(args, elf, limit=max(2_000_000, args.iterations * 1_000_000))
    words = [int(word, 16) for word in re.findall(r"^WORD ([\da-f]+)$", result, re.M)]
    if words[:3] != [0x50460001, 0x50460002, 0x434D0001] or len(words) != 14:
        raise ValueError(result)
    count, clo, chi, ilo, ihi, seed, lst, matrix, state, final, status = words[3:]
    cycles = chi << 32 | clo
    instructions = ihi << 32 | ilo
    if count != args.iterations or [seed, lst, matrix, state] != [0xe9f5, 0xe714, 0x1fd7, 0x8e3a]:
        raise ValueError(f"Unexpected CoreMark CRC or iteration count: {words}")
    report = dict(
        cycles=cycles, instructions=instructions, iterations=count, ipc=instructions / cycles,
        coremark_per_mhz=count * 1_000_000 / cycles, status=status,
        modeled_clock_hz=args.coremark_clock_hz,
        modeled_seconds=cycles / args.coremark_clock_hz,
        optimization=args.optimize, crc=[f"0x{x:04x}" for x in (seed, lst, matrix, state, final)],
    )
    profile = re.search(r"^MEM_PROFILE (\d+) (\d+) (\d+) (\d+)$", result, re.M)
    if profile:
        report["memory_profile"] = dict(zip(
            ("window_cycles", "ram_reads", "ram_stores", "read_wait_cycles"),
            map(int, profile.groups()),
        ))
    report["data_ram_timing"] = "shared_registered" if args.asic else ("registered_read" if args.sram1 else "zero_wait")
    report["pipeline_stages"] = 3 if args.pipeline else 2
    text = json.dumps(report, indent=2)
    print(text)
    (BUILD / "coremark.json").write_text(text + "\n")


def main():
    global BUILD
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", choices=["verilator", "iverilog"], default="verilator")
    for tool in ("verilator", "iverilog", "vvp", "gcc", "nm"):
        default = f"riscv-none-elf-{tool}" if tool in ("gcc", "nm") else tool
        parser.add_argument(f"--{tool}", default=os.environ.get(tool.upper(), default))
    parser.add_argument("--sail", type=Path)
    parser.add_argument("--sail-config", type=Path)
    parser.add_argument("--gate-netlist", type=Path, help="simulate a synthesized mcu_soc Verilog netlist")
    parser.add_argument("--pipeline", action="store_true", help="enable the three-stage core profile")
    parser.add_argument("--sram1", action="store_true", help="model synchronous data RAM with a one-cycle read response")
    parser.add_argument("--soc", action="store_true", help="test the CLINT/PLIC SoC top")
    parser.add_argument("--asic", action="store_true", help="test the real two-stage shared-bus ASIC top")
    parser.add_argument("--asic-debug", action="store_true", help="include the ASIC JTAG and Debug Module in the regression")
    parser.add_argument("--no-fetch-buffer", action="store_true", help="compare ASIC performance without the instruction word buffer")
    parser.add_argument("--no-prefetch", action="store_true", help="compare ASIC performance without speculative sequential fetch")
    parser.add_argument("--no-redirect-fetch", action="store_true", help="compare ASIC performance without early branch-target fetch")
    parser.add_argument("--narrow-fetch", action="store_true", help="compare 32-bit and 64-bit banked instruction fetch")
    parser.add_argument("--fetch-lines", type=int, choices=(1, 2, 4, 8, 16, 32, 64), default=16,
                        help="number of 64-bit instruction buffer lines")
    parser.add_argument("--onehot-rf", action=argparse.BooleanOptionalAction, default=False, help="predecode register-file read addresses in IF")
    parser.add_argument("--rom-address-reg", action=argparse.BooleanOptionalAction, default=True, help="register logic ROM read address at the request edge")
    parser.add_argument("--early-pmp", action=argparse.BooleanOptionalAction, default=False, help="validate the second instruction parcel in IF")
    parser.add_argument("--early-control", action=argparse.BooleanOptionalAction, default=True, help="predecode instruction class in IF")
    parser.add_argument("--latch-operands", action=argparse.BooleanOptionalAction, default=True, help="read and bypass GPR operands at the IF/EX boundary")
    parser.add_argument("--early-decode", action=argparse.BooleanOptionalAction, default=True,
                        help="expand compressed instructions before the EX register (ASIC default)")
    parser.add_argument("--ram-bytes", type=int, choices=[65536, 262144],
                        help="RAM capacity (ASIC defaults to 65536, other profiles to 262144)")
    parser.add_argument("--coverage", action="store_true", help="collect Verilator line and toggle coverage")
    parser.add_argument("--directed-only", action="store_true", help="stop after directed assembly tests")
    parser.add_argument("--dependency-seeds", type=int, default=0, help="run this many mixed dependent RV32IMC streams")
    parser.add_argument("--dependency-operations", type=int, default=1200)
    parser.add_argument("--dependency-only", action="store_true", help="run only mixed dependency streams")
    parser.add_argument("--build-dir", type=Path, help="isolate model and run artifacts under a build directory")
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--riscv-tests", type=Path)
    parser.add_argument("--upstream-waitstates", action="store_true",
                        help="run the upstream ISA suite with I/D memory wait states")
    parser.add_argument("--sim-timeout", type=int, default=240,
                        help="host wall-clock limit in seconds for each RTL simulation")
    parser.add_argument("--coremark", type=Path)
    parser.add_argument("--optimize", choices=["-O2", "-O3", "-Os"], default="-O2")
    parser.add_argument("--iterations", type=int, default=2)
    parser.add_argument("--coremark-clock-hz", type=int, default=100_000_000)
    parser.add_argument("--coremark-only", action="store_true", help="run only the selected CoreMark workload")
    args = parser.parse_args()
    if args.ram_bytes is None:
        args.ram_bytes = 65536 if args.asic else 262144
    if args.asic:
        if args.pipeline or args.gate_netlist or args.upstream_waitstates:
            parser.error("--asic uses the actual fixed two-stage, synchronous shared bus")
        args.soc = True
    elif args.asic_debug:
        parser.error("--asic-debug requires --asic")
    if bool(args.sail) != bool(args.sail_config):
        parser.error("--sail and --sail-config must be supplied together")
    if args.coremark_clock_hz < 1:
        parser.error("--coremark-clock-hz must be positive")
    if args.iterations < 1:
        parser.error("--iterations must be positive")
    if args.coverage and args.sim != "verilator":
        parser.error("--coverage requires --sim verilator")
    if args.coremark_only and not args.coremark:
        parser.error("--coremark-only requires --coremark")
    if args.sim_timeout < 1:
        parser.error("--sim-timeout must be positive")
    if args.dependency_seeds < 0 or args.dependency_operations < 1 or (args.dependency_only and args.dependency_seeds == 0):
        parser.error("dependency streams require positive operation and seed counts")
    if args.upstream_waitstates and not args.riscv_tests:
        parser.error("--upstream-waitstates requires --riscv-tests")
    if args.pipeline and args.gate_netlist:
        parser.error("--pipeline requires an RTL simulator build")
    if args.gate_netlist and not args.soc:
        parser.error("--gate-netlist requires --soc")
    variant = f"{args.sim}-soc" if args.soc else args.sim
    if args.pipeline:
        variant += "-pipeline"
    if args.asic:
        variant += f"-asic-{args.ram_bytes}"
        if args.asic_debug:
            variant += "-debug"
    if args.gate_netlist:
        variant += "-gate"
    BUILD = BUILD_ROOT / variant
    args.binary_dir = Path("build") / f"{variant}-model"
    if args.build_dir:
        BUILD = (ROOT / args.build_dir).resolve()
        if not BUILD.is_relative_to(BUILD_ROOT):
            parser.error("--build-dir must be under build/")
        args.binary_dir = BUILD.relative_to(ROOT) / "model"
    BUILD.mkdir(parents=True, exist_ok=True)
    args.coverage_dir = BUILD.relative_to(ROOT) / "coverage" if args.coverage else None
    if args.coverage_dir:
        (ROOT / args.coverage_dir).mkdir(exist_ok=True)
    (ROOT / args.binary_dir).mkdir(parents=True, exist_ok=True)
    files = ["-f", "rtl/files.f", "sim/mcu_tb.sv"]
    if args.gate_netlist:
        files = ["-DGATE_SIM", args.gate_netlist.resolve().relative_to(ROOT), "sim/mcu_tb.sv"]
    if not args.skip_build:
        if args.sim == "verilator":
            print(command([
                args.verilator, "--binary", "--timing", "-j", "4", "--top-module",
                "mcu_tb", "--Mdir", args.binary_dir, f"-GSOC={int(args.soc)}", f"-GPIPELINE={int(args.pipeline)}",
                f"-GASIC={int(args.asic)}", f"-GRAM_BYTES={args.ram_bytes}",
                f"-GASIC_DEBUG={int(args.asic_debug)}",
                f"-GFETCH_BUFFER={int(not args.no_fetch_buffer)}",
                f"-GPREFETCH={int(not args.no_prefetch)}",
                f"-GREDIRECT_FETCH={int(not args.no_redirect_fetch)}",
                f"-GWIDE_FETCH={int(not args.narrow_fetch)}",
                f"-GFETCH_LINES={args.fetch_lines}",
                f"-GONEHOT_RF={int(args.onehot_rf)}",
                f"-GROM_ADDR_REG={int(args.rom_address_reg)}",
                f"-GEARLY_PMP={int(args.early_pmp)}",
                f"-GEARLY_CONTROL={int(args.early_control)}",
                f"-GLATCH_OPERANDS={int(args.latch_operands)}",
                f"-GEARLY_DECODE={int(args.early_decode)}",
                *(["--coverage-line", "--coverage-toggle"] if args.coverage else []), *files,
            ]))
        else:
            command([args.iverilog, "-g2012", "-s", "mcu_tb", f"-Pmcu_tb.SOC={int(args.soc)}",
                     f"-Pmcu_tb.PIPELINE={int(args.pipeline)}", f"-Pmcu_tb.ASIC={int(args.asic)}",
                     f"-Pmcu_tb.ASIC_DEBUG={int(args.asic_debug)}",
                     f"-Pmcu_tb.RAM_BYTES={args.ram_bytes}", f"-Pmcu_tb.FETCH_BUFFER={int(not args.no_fetch_buffer)}",
                     f"-Pmcu_tb.PREFETCH={int(not args.no_prefetch)}",
                     f"-Pmcu_tb.REDIRECT_FETCH={int(not args.no_redirect_fetch)}",
                     f"-Pmcu_tb.WIDE_FETCH={int(not args.narrow_fetch)}",
                     f"-Pmcu_tb.FETCH_LINES={args.fetch_lines}",
                     f"-Pmcu_tb.ONEHOT_RF={int(args.onehot_rf)}",
                     f"-Pmcu_tb.ROM_ADDR_REG={int(args.rom_address_reg)}",
                     f"-Pmcu_tb.EARLY_PMP={int(args.early_pmp)}",
                     f"-Pmcu_tb.EARLY_CONTROL={int(args.early_control)}",
                     f"-Pmcu_tb.LATCH_OPERANDS={int(args.latch_operands)}",
                     f"-Pmcu_tb.EARLY_DECODE={int(args.early_decode)}",
                     "-o", args.binary_dir / "mcu.vvp", *files])
    if args.coremark_only:
        coremark(args)
        return 0
    for index in range(args.dependency_seeds):
        name = f"dependency-{index:02d}"
        generated = BUILD / f"{name}.S"
        counts = generate_dependencies(generated, seed=0x5a1700+index, operations=args.dependency_operations)
        elf = build_firmware(args, name, [generated.relative_to(ROOT)])
        output = simulate(args, elf, tohost=host_symbol(args, elf), trace=bool(args.sail))
        print(f"Dependency oracle {name} ({args.dependency_operations} operations) {json.dumps(counts)}", output, flush=True)
        if args.sail:
            compare_sail(args, elf)
    if args.dependency_only:
        return 0
    directed = ("soc", "pmp") if args.soc else ("traps", "pmp")
    if args.pipeline and args.sram1:
        directed += ("split_load",)
    for name in directed:
        elf = build_firmware(args, name, [f"tests/{name}.S"])
        for wait in ((False,) if args.asic else (False, True)):
            print(name, "with wait states" if wait else "zero wait states", simulate(args, elf, wait=wait, sram_fault=name == "split_load"))
    if args.directed_only:
        return 0
    partitions = range(6) if args.asic and args.ram_bytes == 65536 else (None,)
    for part in partitions:
        name = "oracle" if part is None else f"oracle-{part}"
        generated = BUILD / f"{name}.S"
        checks = generate(generated, partition=part)
        elf = build_firmware(args, name, [generated.relative_to(ROOT)])
        output = simulate(args, elf, tohost=host_symbol(args, elf), trace=bool(args.sail))
        print(f"Integer oracle {name} ({checks} cases)", output)
        if args.sail:
            compare_sail(args, elf)
    passing = upstream(args, wait=args.upstream_waitstates) if args.riscv_tests else True
    if args.coremark:
        coremark(args)
    return 0 if passing else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except subprocess.CalledProcessError as error:
        print(error.output, file=sys.stderr)
        raise
