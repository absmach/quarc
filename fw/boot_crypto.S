// SPDX-License-Identifier: Apache-2.0
// Private mailbox service. Only public words cross the two MMIO pages.
#include "pmp.h"
    .section .text.init
    .globl _start
    TRAP_VECTORS stopped
    .org 0x80
_start:
    PMP_LOCK halt
    li s0, 0x10000400
    li s1, 0x10000900
    li s4, 0x20000200
    li t0, 1
    sw t0, 0x14(s4)       // Watchdog, 100 ms. It cannot be turned off again.
poll:
    sw zero, 0x10(s4)     // A command finishes well within one period.
    lw s2, 0(s1)          // Claim once, zero when no command is offered.
    beqz s2, poll
    sw zero, 0x28(s0)     // Discard any public upload from a denied command.
    andi s3, s2, 15
    li t0, 2
    beq s3, t0, submit
    li t0, 5
    beq s3, t0, public_key
    li a0, 272
    addi a1, s0, 0x20
    j upload
public_key:
    li a0, 296
    addi a1, s0, 0x30
upload:
    lw t0, 4(s1)
    sw t0, 0(a1)
    addi a0, a0, -1
    bnez a0, upload
submit:
    sw s2, 0(s0)
wait_kue:
    lw t0, 4(s0)
    andi t1, t0, 1
    beqz t1, wait_kue
    li t1, 3              // Idle and done after hardware cleanup.
    bne t0, t1, denied
    li t0, 1
    beq s3, t0, complete
    li t0, 2
    beq s3, t0, generated
    li a0, 272
    addi a1, s0, 0x34
    j download
generated:
    li a0, 296
    addi a1, s0, 0x24
download:
    lw t0, 0(a1)
    sw t0, 8(s1)
    addi a0, a0, -1
    bnez a0, download
complete:
    li t0, 1
    j report
denied:
    li t0, 2
report:
    sw t0, 12(s1)
    j poll
halt:
    wfi
    j halt
// A trap is a deliberate stop, such as an entropy alarm or RMA. It must last
// until an external reset, so the watchdog may not restart the service.
stopped:
    li s4, 0x20000200
1:  sw zero, 0x10(s4)
    j 1b
