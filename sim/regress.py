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


def command(args, **kwargs):
    return subprocess.check_output(
        [str(arg) for arg in args], cwd=ROOT, text=True,
        stderr=subprocess.STDOUT, timeout=240, **kwargs,
    )


def load_elf(elf):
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
        if not BASE <= addr <= addr + memsize <= BASE + 0x40000 or size > memsize:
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
    command([
        args.gcc, "-march=rv32imc_zicsr_zifencei", "-mabi=ilp32",
        "-mcmodel=medany", "-msmall-data-limit=0", "-nostartfiles", "-nostdlib",
        "-Wl,--build-id=none", "-T", "sw/link.ld",
        *extra, *sources, "-lgcc", "-o", elf.relative_to(ROOT),
    ])
    return elf


def simulate(args, elf, *, wait=False, tohost=None, trace=False, limit=2_000_000):
    image = load_elf(elf)
    extra = [f"+image={image.relative_to(ROOT).as_posix()}", f"+max={limit}"]
    if wait:
        extra.append("+waitstates")
    if tohost:
        extra.append(f"+tohost={tohost}")
    if trace:
        extra.append(f"+trace={elf.with_suffix('.trace').relative_to(ROOT).as_posix()}")
    if args.sim == "iverilog":
        runner = [args.vvp, Path("build/mcu.vvp")]
    else:
        suffix = ".exe" if os.name == "nt" else ""
        runner = [BUILD_ROOT / "vlt" / f"Vmcu_tb{suffix}"]
    result = command([*runner, *extra])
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


def upstream(args):
    vendor = args.riscv_tests.resolve()
    report = {}
    for suite in ("rv32ui", "rv32um", "rv32uc", "rv32mi"):
        folder = vendor / "isa" / suite
        makefrag = (folder / "Makefrag").read_text()
        selected = makefrag.split(f"{suite}_sc_tests =", 1)[1].split("\n\n", 1)[0]
        names = selected.replace(chr(92), "").split()
        if suite == "rv32mi":
            names = ["illegal", "shamt", "lw-misaligned", "lh-misaligned", "sw-misaligned", "sh-misaligned"]
        for name in names:
            case = f"{suite}-{name}"
            try:
                elf = build_firmware(args, case, [folder / f"{name}.S"], [
                    "-I", vendor / "env" / "p", "-I", vendor / "isa" / "macros" / "scalar",
                ])
                tohost = host_symbol(args, elf)
                text = simulate(args, elf, tohost=tohost, trace=case == "rv32ui-ma_data")
                report[case] = re.search(r"PASS cycles=\d+", text)[0]
            except subprocess.CalledProcessError as error:
                trace = BUILD / f"{case}.trace"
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
    (BUILD / "riscv-tests.json").write_text(json.dumps(report, indent=2) + "\n")
    return all(text.startswith(("PASS", "XFAIL")) for text in report.values())


def coremark(args):
    source = args.coremark.resolve()
    sources = [source / file for file in (
        "core_list_join.c", "core_main.c", "core_matrix.c", "core_state.c", "core_util.c",
    )]
    flags = [args.optimize, "-fno-builtin", "-ffreestanding",
             "-DPERFORMANCE_RUN=1", f"-DITERATIONS={args.iterations}",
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
        optimization=args.optimize, crc=[f"0x{x:04x}" for x in (seed, lst, matrix, state, final)],
    )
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
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--riscv-tests", type=Path)
    parser.add_argument("--coremark", type=Path)
    parser.add_argument("--optimize", choices=["-O2", "-O3", "-Os"], default="-O2")
    parser.add_argument("--iterations", type=int, default=2)
    args = parser.parse_args()
    if bool(args.sail) != bool(args.sail_config):
        parser.error("--sail and --sail-config must be supplied together")
    if args.iterations < 1:
        parser.error("--iterations must be positive")
    BUILD = BUILD_ROOT / args.sim
    BUILD.mkdir(parents=True, exist_ok=True)
    files = ["-f", "rtl/files.f", "sim/mcu_tb.sv"]
    if not args.skip_build:
        if args.sim == "verilator":
            print(command([
                args.verilator, "--binary", "--timing", "-j", "4", "--top-module",
                "mcu_tb", "--Mdir", "build/vlt", *files,
            ]))
        else:
            command([args.iverilog, "-g2012", "-s", "mcu_tb", "-o", Path("build/mcu.vvp"), *files])
    elf = build_firmware(args, "traps", ["tests/traps.S"])
    for wait in (False, True):
        print("traps", "with wait states" if wait else "zero wait states", simulate(args, elf, wait=wait))
    generated = BUILD / "oracle.S"
    checks = generate(generated)
    elf = build_firmware(args, "oracle", [generated.relative_to(ROOT)])
    output = simulate(args, elf, tohost=host_symbol(args, elf), trace=bool(args.sail))
    print(f"Integer oracle ({checks} cases)", output)
    if args.sail:
        compare_sail(args, elf)
    passing = upstream(args) if args.riscv_tests else True
    if args.coremark:
        coremark(args)
    return 0 if passing else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except subprocess.CalledProcessError as error:
        print(error.output, file=sys.stderr)
        raise
