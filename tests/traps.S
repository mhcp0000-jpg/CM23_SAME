  .section .text.init,"ax",@progbits
  .globl _start
  .macro expect left, right
    bne \left, \right, fail
  .endm
  .macro expect_trap instruction:vararg
    la s2, 99f
    \instruction
    j fail
99:
  .endm

_start:
  li s3, 0
  li s0, 0x10000000
  la t0, handler
  csrw mtvec, t0

  li s1, 11
  expect_trap ecall
  li s1, 3
  expect_trap ebreak
  li s1, 2
  expect_trap .word 0xffffffff
  li s1, 4
  expect_trap lw t0, 1(s0)
  li s1, 6
  expect_trap sh t0, 1(s0)
  li s1, 5
  expect_trap lw t0, 0(s0)
  li s1, 7
  expect_trap sw t0, 0(s0)
  li s1, 1
  expect_trap jalr t0, 0(s0)

  # Last RAM halfword contains the first half of a 32-bit instruction.
  li t0, 0x8003fffe
  li t1, 0x0013
  sh t1, 0(t0)
  fence.i
  li s3, 0x80040000
  expect_trap jalr ra, 0(t0)
  li s3, 0

  li t0, 0x0888
  csrw mie, t0
  csrsi mstatus, 8
  li s1, 0x8000000b
  li t0, 0x1804
  la s2, irq_done
  sw t0, 0x18(s0)
  wfi
irq_done:
  # Set all sources to check priority, then disable external and software.
  li s1, 0x8000000b
  li t0, 7
  la s2, priority_done
  sw t0, 0x18(s0)
  wfi
priority_done:
  li t0, 0x80
  csrw mie, t0
  li s1, 0x80000007
  li t0, 2
  la s2, timer_done
  sw t0, 0x18(s0)
  wfi
timer_done:
  li t0, 0x8
  csrw mie, t0
  li s1, 0x80000003
  li t0, 1
  la s2, software_done
  sw t0, 0x18(s0)
  wfi
software_done:
  la t0, vectors
  ori t0, t0, 1
  csrw mtvec, t0
  li s1, 0x80000003
  li t0, 1
  la s2, vector_done
  sw t0, 0x18(s0)
  wfi
vector_done:
  li t0, 5
  csrw mcountinhibit, t0
  csrr t0, mcycle
  csrr t1, mcycle
  expect t0, t1
  csrr t0, minstret
  csrr t1, minstret
  expect t0, t1
  csrw mcountinhibit, zero
  csrr t0, mcycle
  csrr t1, mcycle
  beq t0, t1, fail
  sw zero, 0x14(s0)
fail:
  li t0, 1
  sw t0, 0x14(s0)
1:
  j 1b

  .balign 4
handler:
  csrr t0, mcause
  expect t0, s1
  beqz s3, 1f
  csrr t1, mtval
  expect t1, s3
1:
  csrr t0, mstatus
  andi t0, t0, 8
  bnez t0, fail
  sw zero, 0x18(s0)
  csrw mepc, s2
  mret


  .balign 4
  .option push
  .option norvc
vectors:
  j fail
  j fail
  j fail
  j handler
  .option pop
