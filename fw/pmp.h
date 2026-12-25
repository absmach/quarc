// pmp.h - trap vectors and locked memory protection for the boot ROM
//
// The firmware runs in machine mode only. Every region is locked, so the rules
// bind machine mode too and nothing but a reset can change them:
//
//   0  0x0000_0000  32 KiB  boot ROM      read, execute
//   1  0x0001_4000  16 KiB  data RAM      read, write
//   2  0x0001_8000  16 KiB  data RAM      read, write
//   3  0x0002_0000   4 KiB  key store     no access
//   4  0x1000_0000   4 KiB  crypto        read, write
//   5  0x2000_0000   4 KiB  peripherals   read, write
//   6-15                    off, locked so that no rule can be added
//
// mseccfg.MMWP denies everything else, mseccfg.MML allows execution only from
// locked executable regions.

#define PMP_NAPOT(base, size) (((base) + (size) / 2 - 1) >> 2)
#define PMP_CFG0     0x989B9B9D    // regions 3..0: none, rw, rw, rx
#define PMP_CFG1     0x80809B9B    // regions 7..4: off, off, rw, rw
#define PMP_CFG_OFF  0x80808080
#define MSECCFG_LOCK 0x3           // MMWP | MML

#define CSR_PMPCFG0  0x3A0
#define CSR_PMPADDR0 0x3B0
#define CSR_MSECCFG  0x747

    .option arch, +zicsr

// 32 vectors at 0x00..0x7F, right before the reset entry at 0x80. After reset
// Ibex takes traps at the boot address, so they work from the first instruction.
.macro TRAP_VECTORS handler
    .option push
    .option norvc
    .rept 32
    j       \handler
    .endr
    .option pop
.endm

.macro PMP_CHECK csr, value, bad
    csrr    t0, \csr
    li      t1, \value
    bne     t0, t1, \bad
.endm

// Set up and lock all regions; jumps to `bad` if any register reads back wrong
.macro PMP_LOCK bad
    li      t0, PMP_NAPOT(0x00000000, 0x8000)
    csrw    CSR_PMPADDR0 + 0, t0
    li      t0, PMP_NAPOT(0x00014000, 0x4000)
    csrw    CSR_PMPADDR0 + 1, t0
    li      t0, PMP_NAPOT(0x00018000, 0x4000)
    csrw    CSR_PMPADDR0 + 2, t0
    li      t0, PMP_NAPOT(0x00020000, 0x1000)
    csrw    CSR_PMPADDR0 + 3, t0
    li      t0, PMP_NAPOT(0x10000000, 0x1000)
    csrw    CSR_PMPADDR0 + 4, t0
    li      t0, PMP_NAPOT(0x20000000, 0x1000)
    csrw    CSR_PMPADDR0 + 5, t0
    li      t0, PMP_CFG0
    csrw    CSR_PMPCFG0 + 0, t0
    li      t0, PMP_CFG1
    csrw    CSR_PMPCFG0 + 1, t0
    li      t0, PMP_CFG_OFF
    csrw    CSR_PMPCFG0 + 2, t0
    csrw    CSR_PMPCFG0 + 3, t0
    csrwi   CSR_MSECCFG, MSECCFG_LOCK
    PMP_VERIFY \bad
    // Acknowledge only after all PMP readbacks pass. Hardware already
    // captured the measured version. This write cannot choose another one.
    li      t0, 0x10000700
    li      t1, 0x51415243
    sw      t1, 8(t0)
    lw      t1, 8(t0)
    addi    t1, t1, -1
    bnez    t1, \bad
.endm

.macro PMP_VERIFY bad
    PMP_CHECK CSR_PMPADDR0 + 0, PMP_NAPOT(0x00000000, 0x8000), \bad
    PMP_CHECK CSR_PMPADDR0 + 1, PMP_NAPOT(0x00014000, 0x4000), \bad
    PMP_CHECK CSR_PMPADDR0 + 2, PMP_NAPOT(0x00018000, 0x4000), \bad
    PMP_CHECK CSR_PMPADDR0 + 3, PMP_NAPOT(0x00020000, 0x1000), \bad
    PMP_CHECK CSR_PMPADDR0 + 4, PMP_NAPOT(0x10000000, 0x1000), \bad
    PMP_CHECK CSR_PMPADDR0 + 5, PMP_NAPOT(0x20000000, 0x1000), \bad
    PMP_CHECK CSR_PMPCFG0 + 0, PMP_CFG0, \bad
    PMP_CHECK CSR_PMPCFG0 + 1, PMP_CFG1, \bad
    PMP_CHECK CSR_PMPCFG0 + 2, PMP_CFG_OFF, \bad
    PMP_CHECK CSR_PMPCFG0 + 3, PMP_CFG_OFF, \bad
    PMP_CHECK CSR_MSECCFG, MSECCFG_LOCK, \bad
.endm
