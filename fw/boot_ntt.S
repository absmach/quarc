// boot_ntt.S - Phase 3 firmware test
// Fills the NTT engine with 0..255, runs the forward NTT, then the inverse
// NTT in place (the forward result stays in the engine's own RAM), verifies
// the round-trip restores every value, and prints "NTT OK\r\n" or "NTT FAIL\r\n".

#include "pmp.h"

#define NTT_BASE    0x10000800
#define NTT_CTRL    0x00
#define NTT_STATUS  0x04
#define NTT_COEFF   0x08

#define UART_BASE    0x20000100
#define UART_TX_DATA 0x00
#define UART_STATUS  0x04
#define UART_TXBUSY  0x01

    .section .text.init
    .globl _start
    TRAP_VECTORS hang
    .org 0x80
_start:
    PMP_LOCK hang
    li      sp, 0x00018000
    li      s0, NTT_BASE
    li      s1, UART_BASE

    // ---- load coefficients 0, 1, ... 255. Distinct values show a lost
    // or repeated coefficient. Adjacent stores and loads are the closest
    // spacing that firmware can request.
    li      t0, 128
    li      t1, 0
    li      t2, 1
1:  sw      t1, NTT_COEFF(s0)
    sw      t2, NTT_COEFF(s0)
    addi    t1, t1, 2
    addi    t2, t2, 2
    addi    t0, t0, -1
    bnez    t0, 1b

    // ---- forward NTT: op=1, go=1 -> 0x11
    li      a0, 0x11
    sw      a0, NTT_CTRL(s0)
    jal     ra, wait_ntt

    // ---- inverse NTT (result already in engine RAM): op=2, go=1 -> 0x12
    li      a0, 0x12
    sw      a0, NTT_CTRL(s0)
    jal     ra, wait_ntt

    // ---- read back; verify every coefficient
    li      t0, 0
    li      t4, 0
    li      a1, 256
2:  lw      t1, NTT_COEFF(s0)
    lw      t2, NTT_COEFF(s0)
    lw      t3, NTT_COEFF(s0)
    lw      t5, NTT_COEFF(s0)
    sub     t1, t1, t0
    addi    t2, t2, -1
    sub     t2, t2, t0
    addi    t3, t3, -2
    sub     t3, t3, t0
    addi    t5, t5, -3
    sub     t5, t5, t0
    or      t4, t4, t1
    or      t4, t4, t2
    or      t4, t4, t3
    or      t4, t4, t5
    addi    t0, t0, 4
    bne     t0, a1, 2b
    beqz    t4, ok

    // "NTT FAIL\r\n"
    li      a0, 'N'; jal ra, putc
    li      a0, 'T'; jal ra, putc
    li      a0, 'T'; jal ra, putc
    li      a0, ' '; jal ra, putc
    li      a0, 'F'; jal ra, putc
    li      a0, 'A'; jal ra, putc
    li      a0, 'I'; jal ra, putc
    li      a0, 'L'; jal ra, putc
    j       done_print

ok:
    // "NTT OK\r\n"
    li      a0, 'N'; jal ra, putc
    li      a0, 'T'; jal ra, putc
    li      a0, 'T'; jal ra, putc
    li      a0, ' '; jal ra, putc
    li      a0, 'O'; jal ra, putc
    li      a0, 'K'; jal ra, putc

done_print:
    li      a0, '\r'; jal ra, putc
    li      a0, '\n'; jal ra, putc

hang:
    wfi
    j       hang

// wait_ntt: poll NTT_STATUS[1] (done). Clobbers t0.
wait_ntt:
3:  lw      t0, NTT_STATUS(s0)
    andi    t0, t0, 2
    beqz    t0, 3b
    ret

// putc: send byte in a0 to UART. Spins until tx_busy clears. Clobbers t0.
putc:
4:  lw      t0, UART_STATUS(s1)
    andi    t0, t0, UART_TXBUSY
    bnez    t0, 4b
    sb      a0, UART_TX_DATA(s1)
    ret

    .size _start, . - _start
