"""Generate mixed dependent RV32IMC streams with independent state checks."""

from random import Random

from oracle import MASK, signed, divide


def generate(path, seed, operations=1200):
    rng = Random(seed)
    regs = list(range(9, 24))
    reg = {r: rng.getrandbits(32) for r in regs}
    memory = bytearray(rng.getrandbits(8) for _ in range(256))
    initial = bytes(memory)
    lines = ['.section .text.init,"ax",@progbits', '.global _start', '_start:',
             '  la x8, test_data', '  la x27, tohost', '  li x29, 3']
    for r, value in reg.items():
        lines.append(f'  li x{r}, 0x{value:08x}')
    register_ops = {
        'add': lambda a,b: a+b, 'sub': lambda a,b: a-b, 'xor': lambda a,b: a^b,
        'and': lambda a,b: a&b, 'or': lambda a,b: a|b, 'sll': lambda a,b: a<<(b&31),
        'srl': lambda a,b: a>>(b&31), 'sra': lambda a,b: signed(a)>>(b&31),
        'slt': lambda a,b: int(signed(a)<signed(b)), 'sltu': lambda a,b: int(a<b),
        'mul': lambda a,b: a*b, 'mulh': lambda a,b: (signed(a)*signed(b))>>32,
        'mulhsu': lambda a,b: (signed(a)*b)>>32, 'mulhu': lambda a,b: (a*b)>>32,
        'div': lambda a,b: divide(signed(a),signed(b))[0], 'divu': lambda a,b: divide(a,b)[0],
        'rem': lambda a,b: divide(signed(a),signed(b))[1], 'remu': lambda a,b: divide(a,b)[1],
    }
    branches = {
        'beq': lambda a,b: a==b, 'bne': lambda a,b: a!=b,
        'blt': lambda a,b: signed(a)<signed(b), 'bge': lambda a,b: signed(a)>=signed(b),
        'bltu': lambda a,b: a<b, 'bgeu': lambda a,b: a>=b,
    }
    previous = regs[0]
    counts = dict(alu=0, load=0, store=0, branch_taken=0, branch_not_taken=0, jump=0, patch=0)

    def checkpoint(index):
        lines.append(f'  li x29, {2*index+3}')
        for r, value in reg.items():
            lines.extend((f'  li x28, 0x{value:08x}', f'  bne x{r}, x28, fail'))

    for i in range(operations):
        choice = rng.randrange(100)
        a = previous if rng.randrange(4) else rng.choice(regs)
        b = rng.choice(regs)
        rd = a if rng.randrange(3) == 0 else rng.choice(regs)
        if choice < 44:
            op = rng.choice(tuple(register_ops))
            lines.append(f'  {op} x{rd}, x{a}, x{b}')
            reg[rd] = register_ops[op](reg[a], reg[b]) & MASK
            previous = rd; counts['alu'] += 1
        elif choice < 58:
            imm = rng.randrange(-32, 32)
            lines.append(f'  addi x{rd}, x{a}, {imm}')
            reg[rd] = (reg[a]+imm) & MASK
            previous = rd; counts['alu'] += 1
        elif choice < 80:
            size = rng.choice((1, 2, 4))
            offset = rng.randrange(0, len(memory)//size) * size
            if choice < 69:
                store_op = {1: "sb", 2: "sh", 4: "sw"}[size]
                lines.append(f'  {store_op} x{a}, {offset}(x8)')
                memory[offset:offset+size] = (reg[a] & ((1 << (size*8))-1)).to_bytes(size, 'little')
                counts['store'] += 1
            unsigned = size != 4 and bool(rng.randrange(2))
            op = {1:'lbu' if unsigned else 'lb', 2:'lhu' if unsigned else 'lh', 4:'lw'}[size]
            lines.append(f'  {op} x{rd}, {offset}(x8)')
            reg[rd] = int.from_bytes(memory[offset:offset+size], 'little', signed=not unsigned) & MASK
            previous = rd; counts['load'] += 1
        elif choice < 94:
            op = rng.choice(tuple(branches))
            if rng.randrange(4) == 0:
                b = a
            taken = branches[op](reg[a], reg[b])
            lines.extend((f'  {op} x{a}, x{b}, .Lskip{i}', f'  addi x{rd}, x{rd}, 1', f'.Lskip{i}:'))
            if not taken:
                reg[rd] = (reg[rd]+1) & MASK
            counts['branch_taken' if taken else 'branch_not_taken'] += 1
        else:
            if rng.randrange(2):
                lines.append(f'  j .Lskip{i}')
            else:
                lines.extend((f'  la x30, .Lskip{i}', '  jalr x0, 0(x30)'))
            lines.extend((f'  addi x{rd}, x{rd}, 7', f'.Lskip{i}:'))
            counts['jump'] += 1
        if i % 32 == 31:
            checkpoint(i+1)

    # Two executable SRAM locations alias at the 16-line cache index.
    # Rewrite a cached instruction and use FENCE.I before executing it again.
    lines.extend(('  la x30, patch_code', '  jalr x31, 0(x30)',
                  '  la x30, patch_alias', '  jalr x31, 0(x30)',
                  '  la x30, patch_code', '  li x28, 0x00748493',
                  '  sw x28, 0(x30)', '  fence.i', '  jalr x31, 0(x30)'))
    reg[9] = (reg[9]+1+3+7) & MASK
    counts['patch'] = 1
    checkpoint(operations+1)
    for offset in range(0, len(memory), 4):
        value = int.from_bytes(memory[offset:offset+4], 'little')
        lines.extend((f'  lw x28, {offset}(x8)', f'  li x30, 0x{value:08x}', '  bne x28, x30, fail'))
    # Use the same HTIF termination sequence as the integer oracle so the
    # existing strict Sail comparison can account for its trailing store.
    lines.extend(('  mv s0, x27', '  li a4, 1', '  sw a4, 0(s0)', '  sw zero, 4(s0)', '1: j 1b',
                  'fail: sw x29, 0(x27)', '2: j 2b', '.section .tohost,"aw",@progbits',
                  '.balign 8', '.global tohost', 'tohost: .dword 0', '.section .data,"aw",@progbits',
                  '.balign 128', 'patch_code: .word 0x00148493, 0x000f8067', '.space 120',
                  'patch_alias: .word 0x00348493, 0x000f8067', '.balign 16', 'test_data:'))
    for offset in range(0, len(initial), 4):
        lines.append(f'  .word 0x{int.from_bytes(initial[offset:offset+4], "little"):08x}')
    path.write_text('\n'.join(lines)+'\n', encoding='ascii')
    return counts
