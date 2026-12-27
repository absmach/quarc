# SPDX-License-Identifier: Apache-2.0
# Ibex reference host only. Machine-only ROM, scratch, input, image
# read alias and response. User-only image execution and test monitor.
.section .entry,"ax"
.option arch, +zicsr
.global _start
_start:
.macro put csr, value
    li t0, \value
    csrw \csr, t0
.endm
.macro check csr, value
    csrr t0, \csr
    li t1, \value
    bne t0, t1, .Lhalt
.endm
    la t0, .Lhalt
    csrw mtvec, t0
    put pmpaddr0, 0x04000fff
    put pmpaddr1, 0x080007ff
    put pmpaddr2, 0x0c00001f
    put pmpaddr3, 0x0c0047ff
    put pmpaddr4, 0x1000003f
    put pmpaddr5, 0x0c00801f
    put pmpaddr6, 0x14000000
    put pmpaddr7, 0x0c00c01f
    put pmpaddr8, 0x0c0107ff
    put pmpcfg0, 0x99999b9d
    put pmpcfg1, 0x991b1c9b
    put pmpcfg2, 0x80808099
    put pmpcfg3, 0x80808080
    csrwi 0x747, 3  # mseccfg.MML | MMWP
    check pmpaddr0, 0x04000fff
    check pmpaddr1, 0x080007ff
    check pmpaddr2, 0x0c00001f
    check pmpaddr3, 0x0c0047ff
    check pmpaddr4, 0x1000003f
    check pmpaddr5, 0x0c00801f
    check pmpaddr6, 0x14000000
    check pmpaddr7, 0x0c00c01f
    check pmpaddr8, 0x0c0107ff
    check pmpcfg0, 0x99999b9d
    check pmpcfg1, 0x991b1c9b
    check pmpcfg2, 0x80808099
    check pmpcfg3, 0x80808080
    check 0x747, 3
    li t0, 0x40000100
    li t1, 1
    sw t1, 0(t0)
    li sp, 0x20004000
    call boot
.balign 4
.Lhalt:
    j .Lhalt

.global enter_user
enter_user:
    # No stack accesses or return to Rust after this point.
    li t0, 0x20000000
    li t1, 0x20004000
.Lwipe:
    sw zero, 0(t0)
    addi t0, t0, 4
    bne t0, t1, .Lwipe
    fence rw, rw
    li t0, 0x30020080
    csrw mepc, t0
    csrw mstatus, zero
    .irp n,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    li x\n, 0
    .endr
    mret
