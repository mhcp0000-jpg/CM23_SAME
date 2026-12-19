  .section .text,"ax",@progbits
  .globl _start
  .macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
  .endm

_start:
  la t0, handler
  csrw mtvec, t0
  li s0, 0x80000000

  # SRAM word/halfword/byte lanes and independent registered reads.
  li t0, 0x12345678
  sw t0, 0(s0)
  li t0, 0xabcd
  sh t0, 2(s0)
  li t0, 0x85
  sb t0, 1(s0)
  sw zero, 4(s0)
  lw t1, 0(s0)
  lw t2, 4(s0)
  expect t1, 0xabcd8578
  expect t2, 0
  lb t2, 1(s0)
  expect t2, -123

  # Copy a routine to SRAM. Its 32-bit ADDI crosses a word and bank boundary.
  la t0, routine
  lw t1, 0(t0)
  lw t2, 4(t0)
  lw t3, 8(t0)
  sw t1, 32(s0)
  sw t2, 36(s0)
  sw t3, 40(s0)
  fence.i
  addi t0, s0, 34
  jalr ra, t0
  expect a0, 42

  # ROM data reads work, writes report an access fault.
  la t0, routine
  lhu t1, 0(t0)
  expect t1, 1
  li s1, 7
  .option push
  .option norvc
  sw zero, 0(t0)
  .option pop
  expect s1, 0

  # Unmapped read returns load access fault.
  li t0, 0x40000000
  li s1, 5
  .option push
  .option norvc
  lw t1, 0(t0)
  .option pop
  expect s1, 0

  # CLINT software IRQ and reset of pending state.
  li s2, 0x02000000
  li t0, 8
  csrw mie, t0
  csrsi mstatus, 8
  li s1, 3
  li t0, 1
  sw t0, 0(s2)
wait_software:
  bnez s1, wait_software
  lw t1, 0(s2)
  expect t1, 0

  # CLINT timer IRQ wakes the core from WFI.
  li s3, 0x02004000
  li t0, 0x0200bff8
  lw t1, 0(t0)
  addi t1, t1, 100
  sw t1, 0(s3)
  sw zero, 4(s3)
  li s1, 7
  li t0, 128
  csrw mie, t0
  wfi
wait_timer:
  bnez s1, wait_timer

  # PLIC source 1, including claim and complete. Bench raises IRQ on mailbox 2.
  li t0, 0x0c000004
  li t1, 3
  sw t1, 0(t0)
  li t0, 0x0c002000
  li t1, 2
  sw t1, 0(t0)
  li t0, 0x800
  csrw mie, t0
  li s1, 11
  sw t1, 8(s0)
wait_external:
  bnez s1, wait_external
  li t0, 1
  sw t0, 8(s0)
  j .

fail:
  li t0, -1
  sw t0, 8(s0)
  j .

  .balign 4
handler:
  csrr t3, mcause
  bltz t3, irq
  bne t3, s1, fail
  csrr t4, mepc
  addi t4, t4, 4
  csrw mepc, t4
  li s1, 0
  mret

irq:
  slli t3, t3, 1
  srli t3, t3, 1
  bne t3, s1, fail
  li t4, 3
  bne t3, t4, timer_or_external
  sw zero, 0(s2)
  li s1, 0
  mret

timer_or_external:
  li t4, 7
  bne t3, t4, external
  li t4, -1
  sw t4, 4(s3)
  li s1, 0
  mret

external:
  li t4, 0x0c200004
  lw t5, 0(t4)
  expect t5, 1
  sw zero, 8(s0)
  # The level source must propagate through the two-flop IRQ synchronizer.
  nop
  nop
  nop
  sw t5, 0(t4)
  li s1, 0
  mret

  .balign 4
routine:
  .2byte 1
  .4byte 0x02a00513
  .4byte 0x00008067
  .2byte 1
  .balign 4
