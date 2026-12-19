"""Build a boot ROM image and test both self-contained MCU profiles."""

from pathlib import Path
import argparse
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BUILD = Path("build/platform")


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True, timeout=120)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tool-prefix", default="riscv-none-elf-")
    parser.add_argument("--iverilog", default="iverilog")
    parser.add_argument("--vvp", default="vvp")
    args = parser.parse_args()
    (ROOT / BUILD).mkdir(parents=True, exist_ok=True)
    elf, binary = BUILD / "boot.elf", BUILD / "boot.bin"
    run(
        args.tool_prefix + "gcc", "-march=rv32imc_zicsr_zifencei", "-mabi=ilp32",
        "-nostdlib", "-Wl,-Ttext=0x10000,--no-relax,--build-id=none",
        "-o", elf, "tests/platform_boot.S",
    )
    run(args.tool_prefix + "objcopy", "-O", "binary", "-j", ".text", elf, binary)
    rom = (ROOT / binary).read_bytes()
    if len(rom) > 1024 or len(rom) % 4:
        raise ValueError("Boot image must contain aligned words and fit in the test ROM")
    padding = struct.pack("<I", 0x0000006F) * ((1024 - len(rom)) // 4)
    words = "".join(f"{word:08x}\n" for (word,) in struct.iter_unpack("<I", rom + padding))
    (ROOT / BUILD / "boot.hex").write_text(words, encoding="ascii")
    for profile in (0, 1):
        model = BUILD / f"platform-{profile}.vvp"
        run(
            args.iverilog, "-g2012", "-s", "platform_tb", f"-Pplatform_tb.PIPELINED={profile}",
            "-o", model, "-f", "rtl/files.f", "sim/platform_tb.sv",
        )
        run(args.vvp, model)
    model = BUILD / "memory.vvp"
    run(args.iverilog, "-g2012", "-s", "platform_memory_tb", "-o", model,
        "-f", "rtl/files.f", "sim/platform_memory_tb.sv")
    run(args.vvp, model)
    model = BUILD / "shared-memory-random.vvp"
    run(args.iverilog, "-g2012", "-s", "shared_memory_random_tb", "-o", model,
        "-f", "rtl/files.f", "sim/shared_memory_random_tb.sv")
    run(args.vvp, model)
    model = BUILD / "asic-platform.vvp"
    run(args.iverilog, "-g2012", "-s", "platform_tb", "-DASIC_PLATFORM_TEST",
        "-Pplatform_tb.PIPELINED=0", "-o", model, "-f", "rtl/files.f", "sim/platform_tb.sv")
    run(args.vvp, model)


if __name__ == "__main__":
    main()
