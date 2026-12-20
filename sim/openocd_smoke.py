"""Run OpenOCD against the simulated JTAG pins using remote_bitbang."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import socket
import subprocess
import time
from pathlib import Path


def relay(listener, simulator):
    connection, _ = listener.accept()
    with connection:
        connection.settimeout(20)
        while commands := connection.recv(4096):
            simulator.stdin.write(commands)
            simulator.stdin.flush()
            reads = commands.count(b"R")
            if reads:
                samples = simulator.stdout.read(reads)
                if len(samples) != reads or any(bit not in b"01" for bit in samples):
                    raise RuntimeError(f"Unexpected remote_bitbang samples {samples!r}")
                connection.sendall(samples)


def gdb_test(invocation, gdb, port):
    log = Path("build/debug-gdb-server.log")
    with log.open("wb") as output, subprocess.Popen(
        invocation, stdout=output, stderr=subprocess.STDOUT
    ) as server:
        try:
            deadline = time.monotonic() + 20
            while f"Listening on port {port} for gdb connections" not in log.read_text(errors="replace"):
                if server.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError(log.read_text(errors="replace"))
                time.sleep(0.05)
            commands = (
                "set architecture riscv:rv32", f"target extended-remote 127.0.0.1:{port}",
                "monitor halt", "set $pc = 0x80000000", "stepi", "p/x $pc",
                "set {int}0x80000100 = 0x12345678", "x/wx 0x80000100", "detach",
            )
            result = subprocess.run(
                [gdb, "--batch", "-nx", *(arg for command in commands for arg in ("-ex", command))],
                capture_output=True, text=True, timeout=30,
            )
            transcript = result.stdout + result.stderr
            print(transcript, end="")
            if result.returncode or "$1 = 0x80000004" not in transcript or "0x12345678" not in transcript:
                raise RuntimeError("GDB register or memory result mismatch")
        finally:
            server.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("--openocd", default="openocd")
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--gdb", help="also test this GDB executable over the OpenOCD server")
    parser.add_argument("--asic", action="store_true", help="exercise the real 64 KiB shared-bus ASIC top")
    parser.add_argument("--functional-image", type=Path, help="optional RV32IMC program binary linked at 0x80001000")
    parser.add_argument("--functional-end", help="terminal hardware breakpoint address of the program")
    parser.add_argument("--functional-expected", type=Path, help="expected signature bytes at 0x80002000")
    args = parser.parse_args()
    if any((args.functional_image, args.functional_end, args.functional_expected)) and (
        not args.asic or not all((args.functional_image, args.functional_end, args.functional_expected)) or args.gdb
    ):
        parser.error("functional test requires --asic, all three functional options and no --gdb")

    with socket.socket() as listener, subprocess.Popen(
        [args.simulator], stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as simulator, ThreadPoolExecutor(max_workers=1) as executor:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(20)
        bridge = executor.submit(relay, listener, simulator)
        port = listener.getsockname()[1]
        gdb_port = "disabled"
        if args.gdb:
            with socket.socket() as endpoint:
                endpoint.bind(("127.0.0.1", 0))
                gdb_port = endpoint.getsockname()[1]
        commands = [
            "adapter driver remote_bitbang", "transport select jtag",
            "remote_bitbang host 127.0.0.1", f"remote_bitbang port {port}",
            "bindto 127.0.0.1",
            f"gdb_port {gdb_port}", "telnet_port disabled", "tcl_port disabled",
            "jtag newtap mcu cpu -irlen 5 -expected-id 0x00000001",
            "target create mcu.cpu riscv -chain-position mcu.cpu",
            "mcu.cpu riscv set_mem_access sysbus",
            "init", "halt",
            "reset halt",
            "if {[get_reg pc] ne {pc " + ("0x00010000" if args.asic else "0x80000000") + "}} {error {reset halt PC mismatch}}",
            *(("mww 0x80000000 0x800000b7", "mww 0x80000014 0x0000006f") if args.asic else ()),
            "reg pc 0x80000000",
            "step",
            "if {[get_reg pc] ne {pc 0x80000004}} {error {single-step PC mismatch}}",
            "mww 0x80000100 0x11223344",
            "verify_image build/debug-openocd-word.bin 0x80000100 bin",
            "reg pc 0x80000014",
            "bp 0x80000014 4",
            "resume", "wait_halt 1000",
            "if {[get_reg pc] ne {pc 0x80000014}} {error {breakpoint PC mismatch}}",
            "rbp 0x80000014",
            *(("bp 0x80000014 4 hw", "reg pc 0x80000014", "resume", "wait_halt 1000",
               "if {[get_reg pc] ne {pc 0x80000014}} {error {hardware breakpoint PC mismatch}}",
               "rbp 0x80000014") if args.asic else ()),
            "resume", "halt",
        ]
        if args.functional_image:
            end = f"0x{int(args.functional_end, 0):08x}"
            image = args.functional_image.as_posix()
            expected = args.functional_expected.as_posix()
            commands += [
                f"load_image {{{image}}} 0x80001000 bin",
                f"verify_image {{{image}}} 0x80001000 bin",
                f"bp {end} 4 hw", "reg pc 0x80001000", "resume", "wait_halt 1000",
                f"if {{[get_reg pc] ne {{pc {end}}}}} {{error {{functional stop PC mismatch}}}}",
                f"verify_image {{{expected}}} 0x80002000 bin",
                f"rbp {end}", "echo OPENOCD_FUNCTIONAL_PASS",
            ]
        commands.append("echo OPENOCD_DEBUG_PASS")
        try:
            with open("build/debug-openocd-word.bin", "wb") as image:
                image.write(bytes.fromhex("44 33 22 11"))
            invocation = [args.openocd]
            if args.verbose:
                invocation.append("-d3")
            for command in (commands if args.gdb else [*commands, "shutdown"]):
                invocation.extend(("-c", command))
            if args.gdb:
                gdb_test(invocation, args.gdb, gdb_port)
            else:
                result = subprocess.run(invocation, capture_output=True, text=True, timeout=120 if args.functional_image else 45)
                output = result.stdout + result.stderr
                print(output, end="")
                if result.returncode or "OPENOCD_DEBUG_PASS" not in output:
                    raise RuntimeError("OpenOCD debug smoke test failed")
                if args.functional_image and "OPENOCD_FUNCTIONAL_PASS" not in output:
                    raise RuntimeError("OpenOCD functional signature test failed")
            try:
                bridge.result(timeout=5)
            except ConnectionResetError:
                if not args.gdb:
                    raise
        finally:
            if simulator.poll() is None:
                simulator.terminate()


if __name__ == "__main__":
    main()
