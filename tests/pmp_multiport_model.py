"""Generate independent simultaneous PMP access checks for all three ports."""

import argparse
from pathlib import Path
from random import Random

from pmp_model import LIMIT, region


def expected(entries, address, size, access, machine, valid):
    if not valid:
        return 1, 0
    if size > 2 or address % (1 << size):
        return 0, 0
    end = address + (1 << size)
    for (low, high), cfg in entries:
        if low < high and address < high and end > low:
            permission = (cfg & access) == access and cfg & 3 != 2
            return int(low <= address and end <= high and (permission or machine and not cfg & 0x80)), 1
    return int(machine), 0


def generate(path, sets, seed):
    rng = Random(seed)
    word_mask = (1 << 30) - 1
    with path.open("w", encoding="ascii") as stream:
        for _ in range(sets):
            base = rng.choice((0, 0x80000000, 0xfffffe00, rng.getrandbits(23) << 9)) >> 2
            cfgs = [rng.getrandbits(8) for _ in range(8)]
            words = [(base + rng.randrange(128)) & word_mask for _ in range(8)]
            for i in range(8):
                if rng.randrange(4) == 0:
                    words[i] = rng.choice((0, word_mask, rng.getrandbits(30)))
                if cfgs[i] & 0x18 == 0x18 and rng.randrange(2):
                    trailing = rng.randrange(31)
                    words[i] = (words[i] & ~((1 << trailing) - 1)) | ((1 << trailing) - 1)
            entries = [(region(cfg, word, words[i-1] if i else 0), cfg)
                       for i, (cfg, word) in enumerate(zip(cfgs, words))]
            edges = [0, LIMIT - 1, base * 4] + [edge for bounds, _ in entries for edge in bounds]
            cfg_bits = sum(cfg << (8 * i) for i, cfg in enumerate(cfgs))
            addr_bits = sum(word << (30 * i) for i, word in enumerate(words))
            fields = [f"{cfg_bits:016x}", f"{addr_bits:060x}"]
            for port in range(3):
                address = (rng.choice(edges) + rng.randrange(-8, 9)) % LIMIT
                if rng.randrange(8) == 0:
                    address = rng.getrandbits(32)
                size = rng.choice((0, 1, 2, 0, 1, 2, rng.randrange(8)))
                if rng.randrange(4):
                    address &= -(1 << size)
                access = rng.choice((1, 2, 4, rng.randrange(8)))
                machine = rng.randrange(2)
                valid = int(rng.randrange(8) != 0)
                permit, matched = expected(entries, address, size, access, machine, valid)
                fields.extend((f"{address:08x}", f"{size:x}", f"{access:x}", f"{machine:x}",
                               f"{valid:x}", f"{permit:x}", f"{matched:x}"))
            stream.write(" ".join(fields) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sets", type=int, default=100000)
    parser.add_argument("--seed", type=lambda value: int(value, 0), default=0x56a32)
    args = parser.parse_args()
    generate(args.output, args.sets, args.seed)
