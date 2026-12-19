  .section .text.init,"ax",@progbits
  .globl _start
_start:
  la sp, __stack_top
  call main
#ifndef HOSTIF_BASE_ADDR
#define HOSTIF_BASE_ADDR 0x10000000
#endif
  li t0, HOSTIF_BASE_ADDR
  sw a0, 0x14(t0)
1:
  wfi
  j 1b
