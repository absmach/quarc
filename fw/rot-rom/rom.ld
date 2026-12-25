/* SPDX-License-Identifier: Apache-2.0 */
/* Evaluation map only. Reset vector at the Ibex boot base plus 0x80. */
ENTRY(_start)
SECTIONS {
    . = 0x10000000;
    .text : {
        . += 0x80;
        KEEP(*(.entry))
        *(.text .text.*)
        *(.rodata .rodata.* .srodata .srodata.*)
    }
    .data : { *(.data .data.* .sdata .sdata.*) }
    .bss : { *(.bss .bss.* .sbss .sbss.* COMMON) }
    ASSERT(SIZEOF(.text) <= 32768, "ROM overflow")
    ASSERT(SIZEOF(.data) + SIZEOF(.bss) == 0, "unexpected writable globals")
    /DISCARD/ : { *(.eh_frame* .comment .riscv.attributes) }
}
