  .section .text.init,"ax",@progbits
  .globl _start, gate_end
_start:
  li t0, 0x80002000
  li t1, 37
  li t2, -9
  mul s0, t1, t2
  sw s0, 0(t0)
  sw zero, 4(t0)
  lw s1, 0(t0)
  addi a0, s1, 333
  bnez a0, fail
  div a1, s0, t2
  rem a2, s0, t2
  bne a1, t1, fail
  bnez a2, fail
  addi a3, a1, 5
  sb a3, 4(t0)
  lbu a4, 4(t0)
  slli a4, a4, 8
  sh a4, 6(t0)
  lhu a5, 6(t0)
  bne a4, a5, fail
  fence.i
  jal a7, target
  j fail
target:
  li s2, 0x5a
  sw s2, 8(t0)
  .option norvc
gate_end:
  j gate_end
fail:
  li s2, -1
  sw s2, 8(t0)
  j gate_end
