// Ibex loopback test. Only the public key and ciphertext pass through RAM.
// The SystemVerilog bench compares the two private session results.
#include "pmp.h"
#define KEM  0x10000400
#define RAM  0x00014000
#define UART 0x20000100

    .section .text.init
    .globl _start
    TRAP_VECTORS fail
    .org 0x80
_start:
    PMP_LOCK fail
    li s0, KEM
1:  lw t0, 4(s0)
    andi t0, t0, 1
    beqz t0, 1b

    li a0, 0x12         // Generate in write-once slot 1.
    jal command
    li a0, 296
    addi a1, s0, 0x24
    addi a2, s0, 0x30
    jal copy_public

    li a0, 5            // Encapsulate to the public key.
    jal command
    li a0, 272
    addi a1, s0, 0x34
    addi a2, s0, 0x20
    jal copy_public

    li a0, 0x11         // Decapsulate using slot 1.
    jal command
    lw t0, 0x18(s0)
    li t1, 1
    bne t0, t1, fail
    lw t0, 0x2c(s0)
    li t1, 4
    bne t0, t1, fail
    la a0, success
    j report

command:
    sw a0, 0(s0)
1:  lw t0, 4(s0)
    andi t1, t0, 1
    beqz t1, 1b
    li t1, 3
    bne t0, t1, fail
    ret

copy_public:
    li t0, RAM
    mv t1, a0
1:  lw t2, 0(a1)
    sw t2, 0(t0)
    addi t0, t0, 4
    addi t1, t1, -1
    bnez t1, 1b
    li t0, RAM
2:  lw t2, 0(t0)
    sw t2, 0(a2)
    addi t0, t0, 4
    addi a0, a0, -1
    bnez a0, 2b
    ret

fail:
    la a0, failure
report:
    li t0, UART
1:  lbu t1, 0(a0)
    beqz t1, halt
2:  lw t2, 4(t0)
    andi t2, t2, 1
    bnez t2, 2b
    sb t1, 0(t0)
    addi a0, a0, 1
    j 1b
halt:
    wfi
    j halt
    .section .rodata
success: .asciz "MLKEM OK\n"
failure: .asciz "MLKEM FAIL\n"
