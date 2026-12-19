  .section .text.init,"ax",@progbits
  .globl _start
  .macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
  .endm
#ifndef HOSTIF_BASE_ADDR
#define HOSTIF_BASE_ADDR 0x10000000
#endif
_start:
  li s0, HOSTIF_BASE_ADDR
  li s1, 0x02000000
  li s2, 0x02004000
  li s3, 0x0c000000
  li s4, 0x0c002000
  li s5, 0x0c200000
  li s6, 0x0200bff8
  li s7, 0
  la t0, trap
  csrw mtvec, t0
  lw t0, 0(s2)
  expect t0, -1
  lw t0, 4(s2)
  expect t0, -1
  lw t0, 0(s1)
  expect t0, 0

  # Software IRQ is delivered by the MMIO register, not a mock IRQ line.
  li t0, 8
  csrw mie, t0
  csrsi mstatus, 8
  li t0, 1
  sw t0, 0(s1)
wait_msip:
  beqz s7, wait_msip
  expect s7, 1
  lw t0, 0(s1)
  expect t0, 0

  # Cross the low word rollover and wake from WFI at the compare value.
  li t0, -12
  sw t0, 0(s6)
  sw zero, 4(s6)
  li t0, 60
  sw t0, 0(s2)
  li t0, 1
  sw t0, 4(s2)
  li t0, 128
  csrw mie, t0
  wfi
wait_timer:
  li t0, 2
  bne s7, t0, wait_timer
  lw t0, 4(s6)
  expect t0, 1

  # Three level sources. Two tie; lower ID wins. Threshold only gates IRQ.
  li t0, 2
  sw t0, 4(s3)
  li t0, 5
  sw t0, 8(s3)
  sw t0, 12(s3)
  li t0, 14
  sw t0, 0(s4)
  li t0, 5
  sw t0, 0(s5)
  li t0, 7
  sw t0, 0x18(s0)
  nop
  nop
  csrr t0, mip
  andi t0, t0, 0x7ff
  expect t0, 0
  csrr t0, mip
  srli t0, t0, 11
  expect t0, 0
  lw t0, 4(s5)
  expect t0, 2
  lw t0, 4(s5)
  expect t0, 3
  lw t0, 4(s5)
  expect t0, 1
  lw t0, 4(s5)
  expect t0, 0
  li t0, 2
  sw t0, 4(s5)
  nop
  nop
  lw t0, 4(s5)
  expect t0, 2
  sw zero, 0x18(s0)
  li t0, 1
  sw t0, 4(s5)
  li t0, 2
  sw t0, 4(s5)
  li t0, 3
  sw t0, 4(s5)
  lw t0, 4(s5)
  expect t0, 0

  sw zero, 0(s5)
  li t0, 0x800
  csrw mie, t0
  li t0, 4
  sw t0, 0x18(s0)
wait_external:
  li t0, 3
  bne s7, t0, wait_external
  sw zero, 0x14(s0)
fail:
  li t0, 1
  sw t0, 0x14(s0)
1: j 1b

  .balign 4
trap:
  csrr t0, mcause
  li t1, 0x80000003
  beq t0, t1, software
  li t1, 0x80000007
  beq t0, t1, timer
  li t1, 0x8000000b
  bne t0, t1, fail
  lw t0, 4(s5)
  expect t0, 3
  sw zero, 0x18(s0)
  nop
  nop
  nop
  sw t0, 4(s5)
  li s7, 3
  mret
software:
  sw zero, 0(s1)
  li s7, 1
  mret
timer:
  li t0, -1
  sw t0, 4(s2)
  li s7, 2
  mret
