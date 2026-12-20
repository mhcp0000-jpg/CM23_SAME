  .section .text.init,"ax",@progbits
  .globl _start
  .macro expect reg, value
    li t6, \value
    bne \reg, t6, fail
  .endm
  .macro illegal value, size
    li s1, 2
    li s3, \value
    la s2, 1f
    .\size \value
    j fail
1:
  .endm
  .macro user target, cause
    li s1, \cause
    la s2, 1f
    li t0, 0x1800
    csrc mstatus, t0
    la t0, \target
    csrw mepc, t0
    mret
1:
  .endm
#ifndef HOSTIF_BASE_ADDR
#define HOSTIF_BASE_ADDR 0x10000000
#endif
#ifndef PMP_TEST_BASE
#define PMP_TEST_BASE 0x80020000
#endif
_start:
  li s0, HOSTIF_BASE_ADDR
  la t0, handler
  csrw mtvec, t0
  li t0, -1
  csrw pmpcfg2, t0
  csrw pmpcfg3, t0
  csrw pmpaddr8, t0
  csrw pmpaddr15, t0
  csrr t0, pmpcfg2
  bnez t0, fail
  csrr t0, pmpcfg3
  bnez t0, fail
  csrr t0, pmpaddr8
  bnez t0, fail
  csrr t0, pmpaddr15
  bnez t0, fail
  li t0, 0x16
  csrw pmpcfg0, t0
  csrr t0, pmpcfg0
  expect t0, 0x10
  csrw pmpcfg0, zero
  la s3, user_ecall
  user user_ecall, 1

  # First matching entry wins over the permissive NAPOT fallback.
  li s4, PMP_TEST_BASE + 0x1000
  srli t0, s4, 2
  csrw pmpaddr0, t0
  la t0, split_upper
  srli t0, t0, 2
  csrw pmpaddr1, t0
  li t0, -1
  csrw pmpaddr2, t0
  csrr t0, pmpaddr2
  expect t0, 0x3fffffff
  li t0, 0x001f1010
  csrw pmpcfg0, t0

  # Unlocked entries are ignored for machine access.
  li t0, 0x13579bdf
  sw t0, 0(s4)
  lw t1, 0(s4)
  expect t1, 0x13579bdf
  mv s3, s4
  user user_load, 5
  mv s3, s4
  user user_store, 7
  la s3, split_upper
  user split_insn, 1
  la s3, user_csr
  lw s3, 0(s3)
  user user_csr, 2
  li s3, 0
  user user_ecall, 8

  # MPRV uses MPP for data but still fetches in machine mode.
  li s1, 5
  mv s3, s4
  la s2, after_mprv
  li t0, 0x1800
  csrc mstatus, t0
  li t0, 0x20000
  csrs mstatus, t0
  lw t0, 0(s4)
  j fail
after_mprv:
  # A locked TOR entry must precede the permissive NAPOT entry.
  csrw pmpcfg0, zero
  li s4, PMP_TEST_BASE + 0x2000
  srli t0, s4, 2
  csrw pmpaddr3, t0
  addi t1, t0, 1
  csrw pmpaddr4, t1
  li t2, 0x89
  csrw pmpcfg1, t2
  csrw pmpaddr3, zero
  csrw pmpaddr4, zero
  csrw pmpcfg1, zero
  csrr t2, pmpaddr3
  bne t0, t2, fail
  csrr t2, pmpaddr4
  bne t1, t2, fail
  csrr t2, pmpcfg1
  expect t2, 0x89
  lw t2, 0(s4)
  li s1, 7
  mv s3, s4
  la s2, after_locked
  sw zero, 0(s4)
  j fail
after_locked:
  # Check all counter write paths while automatic increments are inhibited.
  li t0, 5
  csrw mcountinhibit, t0
  li t0, 0x87654321
  csrw mcycle, t0
  csrw minstret, t0
  li t1, 0x12345678
  csrw mcycleh, t1
  csrw minstreth, t1
  csrr t2, mcycle
  bne t0, t2, fail
  csrr t2, minstret
  bne t0, t2, fail
  csrr t2, mcycleh
  bne t1, t2, fail
  csrr t2, minstreth
  bne t1, t2, fail

  # Exercise every byte carry and the full 64-bit wrap. The enable write
  # executes with counters inhibited; the following two instructions retire.
  li t0, -1
  csrw mcycle, t0
  csrw mcycleh, t0
  csrw minstret, t0
  csrw minstreth, t0
  csrwi mcountinhibit, 0
  nop
  csrwi mcountinhibit, 5
  csrr t2, minstret
  expect t2, 1
  csrr t2, minstreth
  expect t2, 0
  csrr t2, mcycleh
  expect t2, 0
  csrr t2, mcycle
  beqz t2, fail

  li t0, -2
  csrw minstret, t0
  li t0, 0x12345678
  csrw minstreth, t0
  csrwi mcountinhibit, 0
  nop
  nop
  csrwi mcountinhibit, 5
  csrr t2, minstret
  expect t2, 1
  csrr t2, minstreth
  expect t2, 0x12345679
  csrw mcountinhibit, zero

  illegal 0x00002063, word
  illegal 0x20200073, word
  illegal 0x6000, 2byte
  illegal 0xe000, 2byte
  illegal 0x8000, 2byte
  illegal 0x9c01, 2byte
  illegal 0x9c21, 2byte
  illegal 0x9c41, 2byte
  illegal 0x9c61, 2byte
  illegal 0x6002, 2byte
  illegal 0xe002, 2byte
  li s1, 3
  la s3, c_breakpoint
  la s2, after_c_breakpoint
c_breakpoint:
  .2byte 0x9002
  j fail
after_c_breakpoint:
  sw zero, 0x14(s0)
fail:
  li t0, 1
  sw t0, 0x14(s0)
1: j 1b

  .balign 4
handler:
  csrr t0, mcause
  bne t0, s1, fail
  csrr t0, mtval
  bne t0, s3, fail
  li t0, 0x20000
  csrc mstatus, t0
  li t0, 0x1800
  csrs mstatus, t0
  csrw mepc, s2
  mret

user_load:
  lw t0, 0(s4)
  j fail
user_store:
  sw zero, 0(s4)
  j fail
  .balign 4
user_csr:
  csrr t0, mstatus
  j fail
user_ecall:
  ecall
  j fail
  .balign 4
  .2byte 0x0001
split_insn:
  .2byte 0x0013
split_upper:
  .2byte 0x0000
  j fail
