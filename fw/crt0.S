// crt0.S - C runtime for Quarc firmware
// Sets up the stack, zeroes .bss, copies .data from ROM (LMA) to DRAM (VMA)
// and calls main. C programs are linked into the 32 KiB boot ROM.
//
// The bus maps the ROM region on the data port (read-only) so .rodata and
// .data initialisers stored in the ROM are readable by the program.

#include "pmp.h"

    .section .text.init
    .globl _start
    TRAP_VECTORS trap
    // Ibex boots at boot_addr[31:8]||0x80 == 0x80.
    .org 0x80

_start:
    // Memory protection comes first; nothing runs if it cannot be set up
    PMP_LOCK hang

    // stack grows down from the top of DRAM (0x0001_4000 + 32 KiB)
    li      sp, 0x0001C000

    // zero .bss
    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b

    // copy .data from LMA (ROM) to VMA (DRAM)
2:  la      t0, __data_lma
    la      t1, __data_start
    la      t2, __data_end
3:  bgeu    t1, t2, 4f
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    j       3b

4:  jal     main

hang:
    wfi
    j       hang

// Any trap is fatal: report it and stop. C code may be broken here, so this
// uses no stack.
trap:
    li      t0, 0x20000100          // UART
    la      t1, trap_msg
1:  lbu     t2, 0(t1)
    beqz    t2, hang
2:  lw      t3, 4(t0)
    andi    t3, t3, 1
    bnez    t3, 2b
    sb      t2, 0(t0)
    addi    t1, t1, 1
    j       1b

    .section .rodata
trap_msg: .asciz "TRAP FAIL\r\n"

    .section .text.init
    .size _start, . - _start
