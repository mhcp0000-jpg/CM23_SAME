  .section .text.init,"ax",@progbits
  .globl _start
_start:
  la sp, __stack_top
  call main
  li t0, 0x10000000
  sw a0, 0x14(t0)
1:
  wfi
  j 1b
