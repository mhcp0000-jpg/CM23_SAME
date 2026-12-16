  .section .text.init,"ax",@progbits
  .globl _start
_start:
  li s0, 0x10000000
  li s1, 0x8003f000
  li s2, 0x8003e000
  la t0, handler
  csrw mtvec, t0
  li t0, 0x807f01fe
  sw t0, 0(s2)
  sw t0, 4(s2)
  lw t1, 0(s2)
  lw t2, 4(s2)
  bne t1, t2, fail
  lb t1, 0(s2)
  addi t1, t1, 2
  bnez t1, fail
  lhu t1, 2(s2)
  li t2, 0x807f
  bne t1, t2, fail

  li t1, 17
  li t2, 21
  sw zero, 8(s2)
faulting_read:
  lw t1, 0(s1)
  # This independent store must never issue on the fault response cycle.
  sw t2, 8(s2)
  j fail
resume:
  li t0, 17
  bne t0, t1, fail
  lw t0, 8(s2)
  bnez t0, fail
  sw zero, 0x14(s0)
fail:
  li t0, 1
  sw t0, 0x14(s0)
1:
  j 1b

  .balign 4
handler:
  csrr t3, mcause
  li t4, 5
  bne t3, t4, fail
  csrr t3, mtval
  bne t3, s1, fail
  csrr t3, mepc
  la t4, faulting_read
  bne t3, t4, fail
  la t3, resume
  csrw mepc, t3
  mret
