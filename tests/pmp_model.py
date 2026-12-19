"""Generate PMP decoder vectors from a byte-interval architectural model."""

import argparse
from pathlib import Path
from random import Random

LIMIT = 1 << 32


def region(cfg, word, previous):
    mode = (cfg >> 3) & 3
    if mode == 1:
        return previous * 4, word * 4
    if mode == 2:
        return word * 4, word * 4 + 4
    if mode == 3:
        trailing = 0
        while word & (1 << trailing):
            trailing += 1
        length = 1 << (trailing + 3)
        low = (word * 4) & -length
        return low, min(low + length, LIMIT)
    return 0, 0


def allow(entries, address, size, access, machine):
    end = address + (1 << size)
    if end > LIMIT:
        return False
    for (low, high), cfg in entries:
        if low < high and address < high and end > low:
            permission = cfg & access == access and cfg & 3 != 2
            return low <= address and end <= high and (permission or machine and not cfg & 0x80)
    return bool(machine)


def generate(path, sets, seed, natural=False):
    rand = Random(seed)
    with path.open("w") as stream:
        for _ in range(sets):
            # Adjacent and overlapping entries plus the CPU address-space ends.
            base = rand.choice((0, 0xfffffe00, 0x80000000, rand.getrandbits(23) << 9))
            cfgs = [rand.getrandbits(5) | (rand.randrange(2) << 7) for _ in range(8)]
            words = [(base // 4) + rand.randrange(128) for _ in range(8)]
            for i in range(8):
                if (cfgs[i] >> 3) & 3 == 3 and rand.randrange(2):
                    length_bits = rand.randrange(1, 31)
                    words[i] = (words[i] & -(1 << length_bits)) | ((1 << (length_bits - 1)) - 1)
            if rand.randrange(8) == 0:
                words[-1] = (1 << 30) - 1
                cfgs[-1] |= 0x18
            entries = [
                (region(cfg, word, words[i-1] if i else 0), cfg)
                for i, (cfg, word) in enumerate(zip(cfgs, words))
            ]
            edges = [0, LIMIT - 1, base] + [edge for bounds, _ in entries for edge in bounds]
            for _ in range(12):
                address = (rand.choice(edges) + rand.randrange(-5, 6)) % LIMIT
                size = rand.randrange(3)
                if natural:
                    address &= -(1 << size)
                access = 1 << rand.randrange(3)
                machine = rand.randrange(2)
                expected = int(allow(entries, address, size, access, machine))
                cfg_bits = sum(cfg << (8 * i) for i, cfg in enumerate(cfgs))
                addr_bits = sum(word << (30 * i) for i, word in enumerate(words))
                stream.write(f"{cfg_bits:016x} {addr_bits:060x} {address:08x} "
                             f"{size:x} {access:x} {machine:x} {expected:x}\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sets", type=int, default=10000)
    parser.add_argument("--seed", type=lambda value: int(value, 0), default=0x23)
    parser.add_argument("--natural", action="store_true", help="generate naturally aligned byte, halfword and word accesses")
    args = parser.parse_args()
    generate(args.output, args.sets, args.seed, args.natural)
