"""Count adjacent load dependencies from an RTL trace and its ELF disassembly."""

import argparse
from collections import Counter
from pathlib import Path
import re

LOADS = set("lb lbu lh lhu lw c.lw c.lwsp".split())
STORES = set("sb sh sw c.sw c.swsp".split())
WRITE_FIRST = set("""
    add addi and andi auipc jal jalr lui mul mulh mulhu mulhsu div divu rem remu
    or ori sll slli slt slti sltiu sltu sra srai srl srli sub xor xori
    c.mv c.li c.lui c.addi4spn csrrs csrrc csrrw
""".split()) | LOADS
READ_FIRST = set("""
    beq bne blt bltu bge bgeu c.beqz c.bnez c.j c.jal c.jr c.jalr
    c.add c.addi c.addi16sp c.and c.andi c.or c.slli c.srai c.srli c.sub c.xor
""".split()) | STORES


def analyze(trace, disassembly):
    listing = disassembly.read_text()
    rows = re.compile(r"^ *([0-9a-f]+):[ \t]+[0-9a-f]+[ \t]+([.\w]+)(?:[ \t]+([^#\n]*))?", re.M)
    decoded = {int(pc, 16): (op, args) for pc, op, args in rows.findall(listing)}
    start = int(re.search(r"^([0-9a-f]+) <start_time>:", listing, re.M)[1], 16)
    stop = int(re.search(r"^([0-9a-f]+) <stop_time>:", listing, re.M)[1], 16)

    counts = Counter()
    active = False
    previous_load_rd = None
    expected_pc = None
    with trace.open() as stream:
        for line in stream:
            pc, raw, rd, *_ = line.split()
            if pc == "trap":
                previous_load_rd = None
                expected_pc = None
                continue
            pc, rd = int(pc, 16), int(rd, 16)
            if pc == stop and active:
                break
            if pc == start:
                active = True
            if not active:
                continue

            if expected_pc is not None and pc != expected_pc:
                counts["nonsequential_transfers"] += 1
            expected_pc = pc + (4 if int(raw, 16) & 3 == 3 else 2)
            mnemonic, args = decoded[pc]
            if previous_load_rd is not None:
                if mnemonic not in WRITE_FIRST | READ_FIRST:
                    raise ValueError(f"Unsupported successor instruction: {mnemonic} at {pc:#x}")
                regs = [int(reg) for reg in re.findall(r"\bx([0-9]+)\b", args)]
                if mnemonic in WRITE_FIRST:
                    regs = regs[1:]
                if mnemonic in {"c.addi4spn", "c.addi16sp"}:
                    regs.append(2)
                if previous_load_rd != 0 and previous_load_rd in regs:
                    counts["load_use"] += 1
                elif mnemonic in LOADS | STORES:
                    counts["independent_memory"] += 1
                else:
                    counts["independent_other"] += 1
            previous_load_rd = rd if mnemonic in LOADS else None
        else:
            raise ValueError("The trace does not contain a complete timed CoreMark window")
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("disassembly", type=Path, help="objdump -d -M no-aliases,numeric output")
    args = parser.parse_args()
    for name, count in sorted(analyze(args.trace, args.disassembly).items()):
        print(f"{name}: {count}")
