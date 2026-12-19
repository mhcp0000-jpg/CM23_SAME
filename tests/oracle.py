"""Generate reproducible integer firmware with a Python arithmetic oracle."""

from pathlib import Path
from random import Random

MASK = 0xffff_ffff


def signed(value):
    return (value ^ 0x80000000) - 0x80000000


def divide(lhs, rhs):
    if rhs == 0:
        return -1, lhs
    quotient = abs(lhs) // abs(rhs)
    if (lhs < 0) != (rhs < 0):
        quotient = -quotient
    return quotient, lhs - quotient * rhs


def generate(path: Path, seed=0x23, partition=None):
    random = Random(seed)
    edges = (0, 1, 2, 31, 32, 0x7fffffff, 0x80000000, 0xfffffffe, MASK)
    ops = {
        "add": lambda a, b: a + b,
        "sub": lambda a, b: a - b,
        "sll": lambda a, b: a << (b & 31),
        "slt": lambda a, b: int(signed(a) < signed(b)),
        "sltu": lambda a, b: int(a < b),
        "xor": lambda a, b: a ^ b,
        "srl": lambda a, b: a >> (b & 31),
        "sra": lambda a, b: signed(a) >> (b & 31),
        "or": lambda a, b: a | b,
        "and": lambda a, b: a & b,
        "mul": lambda a, b: a * b,
        "mulh": lambda a, b: (signed(a) * signed(b)) >> 32,
        "mulhsu": lambda a, b: (signed(a) * b) >> 32,
        "mulhu": lambda a, b: (a * b) >> 32,
        "div": lambda a, b: divide(signed(a), signed(b))[0],
        "divu": lambda a, b: divide(a, b)[0],
        "rem": lambda a, b: divide(signed(a), signed(b))[1],
        "remu": lambda a, b: divide(a, b)[1],
    }
    lines = [
        '.section .text.init,"ax",@progbits', ".global _start", "_start:",
        "  la s0, tohost",
    ]
    checks = 0
    for op_index, (op, evaluate) in enumerate(ops.items()):
        operands = [(a, b) for a in edges for b in edges]
        operands += [(random.getrandbits(32), random.getrandbits(32)) for _ in range(96)]
        for a, b in operands:
            checks += 1
            expected = evaluate(a, b) & MASK
            rd = random.choice(("a0", "a1", "a2"))
            if partition is not None and op_index // 3 != partition:
                checks -= 1
                continue
            lines += [
                f"  li a0, 0x{a:08x}", f"  li a1, 0x{b:08x}",
                f"  {op} {rd}, a0, a1", f"  li a3, 0x{expected:08x}",
                f"  beq {rd}, a3, 1f", f"  li a4, {checks}",
                "  slli a4, a4, 1", "  ori a4, a4, 1", "  sw a4, 0(s0)", "1:",
            ]
    lines += [
        "  li a4, 1", "  sw a4, 0(s0)", "  sw zero, 4(s0)", "1: j 1b",
        '.section .tohost,"aw",@progbits', ".balign 8", ".global tohost",
        "tohost: .dword 0",
    ]
    path.write_text("\n".join(lines) + "\n")
    return checks
