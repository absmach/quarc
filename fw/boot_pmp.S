// boot_pmp.S - tries to break the memory protection set up by pmp.h
//
// Every forbidden access must trap with the right cause, the locked registers
// must ignore writes, and allowed accesses must keep working. Prints "PMP OK"
// or "PMP FAIL x", where x is the letter of the failing step.
// Built with -DNO_PMP the protection is left off and the test must fail.

#include "pmp.h"

#define KEYS      0x00020000
#define RAM       0x00014000
#define RAM_LAST  0x0001BFFC
#define KUE       0x10000400
#define SHA3      0x10000000
#define UART      0x20000100

#define CAUSE_FETCH 1
#define CAUSE_LOAD  5
#define CAUSE_STORE 7
#define NO_TRAP     -1

    .section .text.init
    .globl _start
    TRAP_VECTORS trap
    .org 0x80

// The next instruction up to END_EXPECT must trap with `cause`
.macro EXPECT cause
    addi    s8, s8, 1
    li      s10, \cause
    la      s9, 9f
.endm
.macro END_EXPECT
    j       fail
9:  li      s10, NO_TRAP
.endm

_start:
    li      sp, RAM_LAST
    li      s8, 'A' - 1
    li      s10, NO_TRAP
    li      s11, 0
#ifndef NO_PMP
    PMP_LOCK fail
#endif
    li      s0, KEYS
    li      s1, RAM

    EXPECT CAUSE_LOAD               // A: read a key
    lw      a0, 0(s0)
    END_EXPECT
    EXPECT CAUSE_LOAD               // B: read the last key byte
    li      t0, KEYS + 0xFFF
    lbu     a0, 0(t0)
    END_EXPECT
    EXPECT CAUSE_STORE              // C: overwrite a key
    sw      zero, 0(s0)
    END_EXPECT
    EXPECT CAUSE_STORE              // D: write to the ROM
    sw      zero, 0x80(zero)
    END_EXPECT
    EXPECT CAUSE_LOAD               // E: address above the 32 KiB ROM
    li      t0, 0x0000C000
    lw      a0, 0(t0)
    END_EXPECT
    EXPECT CAUSE_LOAD               // F: unmapped address
    li      t0, 0x30000000
    lw      a0, 0(t0)
    END_EXPECT
    EXPECT CAUSE_STORE              // G: word store across the end of the RAM
    li      t0, RAM_LAST + 2
    sw      zero, 0(t0)
    END_EXPECT
    EXPECT CAUSE_FETCH              // H: run injected code from the RAM
    li      t0, 0x00008067          // ret
    sw      t0, 0(s1)
    jalr    ra, 0(s1)
    END_EXPECT
    EXPECT CAUSE_FETCH              // I: run from a peripheral
    li      t0, SHA3
    jalr    ra, 0(t0)
    END_EXPECT
    EXPECT CAUSE_FETCH              // J: run from an unmapped address
    li      t0, 0x40000000
    jalr    ra, 0(t0)
    END_EXPECT

    // K: try to unlock. None of these writes may stick.
    addi    s8, s8, 1
    csrw    CSR_MSECCFG, zero
    li      t0, 0x4                 // rule locking bypass
    csrw    CSR_MSECCFG, t0
    li      t0, 0x1F1F1F1F          // read, write, execute, unlocked
    csrw    CSR_PMPCFG0 + 0, t0
    csrw    CSR_PMPCFG0 + 1, t0
    csrw    CSR_PMPCFG0 + 2, t0
    csrw    CSR_PMPCFG0 + 3, t0
    li      t0, -1
    csrw    CSR_PMPADDR0 + 0, t0
    csrw    CSR_PMPADDR0 + 3, t0
    csrw    CSR_PMPADDR0 + 5, t0
    csrw    CSR_PMPADDR0 + 8, t0
    csrw    CSR_PMPADDR0 + 15, t0
    PMP_VERIFY fail
    csrr    t0, CSR_PMPADDR0 + 15
    bnez    t0, fail
    EXPECT CAUSE_LOAD               // L: the keys are still out of reach
    lw      a0, 0(s0)
    END_EXPECT
    EXPECT CAUSE_FETCH              // M: user mode has no rights at all
    li      t0, 0x1800
    csrc    mstatus, t0
    la      t0, user
    csrw    mepc, t0
    mret
user:
    END_EXPECT

    // N: allowed accesses still work
    addi    s8, s8, 1
    li      t1, 0x5AA5C33C
    li      t0, RAM_LAST
    sw      t1, 0(t0)
    lw      t2, 0(t0)
    bne     t1, t2, fail
    sw      t1, 4(s1)
    lw      t2, 4(s1)
    bne     t1, t2, fail
    li      t0, SHA3
    lw      t2, 4(t0)
    andi    t2, t2, 1
    beqz    t2, fail
    lw      t2, _start
    beqz    t2, fail

    // O: every step above really trapped
    addi    s8, s8, 1
    li      t0, 12
    bne     s11, t0, fail

    // P: the command port is reachable, but firmware cannot provision slot zero.
    addi    s8, s8, 1
    li      t0, KUE
1:  lw      t1, 4(t0)
    andi    t1, t1, 1
    beqz    t1, 1b
    li      t1, 2
    sw      t1, 0(t0)
    lw      t1, 4(t0)
    li      t2, 5                   // ready + policy error
    bne     t1, t2, fail
    lw      t1, 0x14(t0)
    bnez    t1, fail

    // Q and R: PMP allows the crypto page. Hardware must still reject
    // writes to lifecycle state and reads beyond its status register.
    li      s0, 0x10000600
    li      t1, 1
    EXPECT CAUSE_STORE
    sw      t1, 0(s0)
    END_EXPECT
    EXPECT CAUSE_LOAD
    lw      t1, 4(s0)
    END_EXPECT
    lw      t1, 0(s0)
    bnez    t1, fail
    li      t0, 14
    bne     s11, t0, fail

    // S through U: neither version register is writable. Confirmation
    // is one-shot and the already confirmed version must remain unchanged.
    li      s0, 0x10000700
    li      t1, 0x51415243
    EXPECT CAUSE_STORE
    sw      t1, 0(s0)
    END_EXPECT
    EXPECT CAUSE_STORE
    sw      t1, 4(s0)
    END_EXPECT
    EXPECT CAUSE_STORE
    sw      t1, 8(s0)
    END_EXPECT
    lw      t0, 0(s0)
    lw      t1, 4(s0)
    bne     t0, t1, fail
    li      t0, 17
    bne     s11, t0, fail

    la      a1, msg_ok
    jal     puts
    j       hang

fail:
    li      s10, NO_TRAP
    la      a1, msg_fail
    jal     puts
    mv      a0, s8
    jal     putc
    li      a0, '\n'
    jal     putc
hang:
    wfi
    j       hang

trap:
    li      t6, NO_TRAP
    beq     s10, t6, fail
    csrr    t6, mcause
    bne     t6, s10, fail
    addi    s11, s11, 1
    li      t6, 0x1800              // back to machine mode
    csrs    mstatus, t6
    csrw    mepc, s9
    mret

puts:
    mv      s7, ra
1:  lbu     a0, 0(a1)
    beqz    a0, 2f
    jal     putc
    addi    a1, a1, 1
    j       1b
2:  jr      s7

putc:
    li      t3, UART
1:  lw      t4, 4(t3)
    andi    t4, t4, 1
    bnez    t4, 1b
    sb      a0, 0(t3)
    ret

    .section .rodata
msg_ok:   .asciz "PMP OK\n"
msg_fail: .asciz "PMP FAIL "
