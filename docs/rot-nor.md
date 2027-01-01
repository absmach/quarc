# SPI NOR firmware storage

The optional [storage top](../rtl/rot/quarc_rot_nor_storage.sv) connects
the [slot controller](rot-slots.md) to a dedicated serial NOR device.
Compile `-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_nor.f`. The top
includes the [flash adapter](rot-platform.md), address translation,
selector journal and SPI master. Keep the same `AddrBits` as the slots.
Connect logical request, write, address, data and return idle, done,
error and readback. Route raw readback through the [repair controller](rot-repair.md)
when installed. Drive grant and repair from protected hardware. Use the same
resets and abort as the slot sequencer.

## Provisioned layout

`Base` is a 24-bit byte address aligned to 4096 bytes. Each bank holds
one length word and 2^AddrBits payload words, rounded up to whole sectors.
Use 1–20 address bits and fit the entire allocation below 16 MiB. The
default 4096-word configuration reserves the following exclusive range.

| Bytes, inclusive | Allocation |
| --- | --- |
| 0x100000–0x104fff | A, five sectors |
| 0x105000–0x109fff | B, five sectors |
| 0x10a000–0x10afff | Even selector generation |
| 0x10b000–0x10bfff | Odd selector generation |

Store each word most significant byte first, including its length. An
external provisioning tool must prepare a verified initial image in A,
write `0x0000ffff` to the first word of the even sector and leave the odd
sector erased. Check the actual board partition map before assigning
addresses. Never overlap FPGA configuration, recovery, policy or keys.

## Publication and restart

Each sector's first word holds a 16-bit generation followed by its
ones' complement. Even generations select A, odd generations B. A read
checks complement and sector parity. A single valid record wins. Two
valid records must be consecutive and the larger generation wins.
No valid record or a conflict returns selector zero for fallback.

After the slot controller confirms the replacement, the backend rereads
both records and checks the requested switch. It erases only the older
or invalid sector, checks its record word is blank, programs the successor
and verifies it. The slot controller then reads both sectors again.
Cold restart needs no volatile journal history.

An interrupted erase of a valid codeword can only leave it unchanged or
break a complementary bit pair. Starting from all ones, a partial program
can only form a valid pair when its intended zero has been written.
This reasoning assumes monotonic bit transitions, independent erase
sectors and stable reads. It does not cover arbitrary damage, rollback
of external media, malicious bus traffic or unstable cells. Enforce
signature verification and a separate protected policy floor on every boot.

Generation 65535 remains readable. Wrap, conflicting generations and
absence of both records prohibit updates before bank erase, even during
repair. Use trusted maintenance to reprovision these cases. Unlike the
generic logical word model, this backend cannot reconstruct two lost
records from a recovery request. Budget wear for both banks and records.

## Device and timing contract

The reference protocol follows the [W25Q128JV data sheet](https://www.mouser.com/catalog/specsheets/Winbond-Electronics-Corporation_W25Q128JV_Series.pdf).
Use standard single-lane mode 0, 24-bit addressing, 4 KiB sector erase
(20h), four-byte page program (02h), read (03h), write enable (06h)
and status register 1 (05h). The master checks BUSY before commands,
checks WEL before writing, waits for completion and checks WEL cleared.
Each programmed word is read back. Erase completion relies on device
status. Only the journal blank word is explicitly checked after erase.

At 25 MHz the serial clock is 12.5 MHz. Chip select stays high for at
least four clocks between commands, 80 ns at 50 MHz. The device needs 50 ns
after a write. Ensure pin timing, power-up
delay, chip-select pull-up, device identity, wake state, protection,
write endurance and exclusive pin ownership at the platform boundary.
Provide an awake device in standard SPI mode. There is no automatic
part detection, quad mode, flash reset, wake sequence or wear leveling.
Select a device that permits repeated distinct word programs per page.
Size `SpiTimeoutBits` for one command including polling and `TimeoutBits`
for a complete logical operation including every bank sector. Defaults
give approximately 1.34 and 10.74 seconds at 25 MHz. Increase outer
repair and boot deadlines for the chosen part, image and diagnostics.
Revocation stops further commands. A launched write can still complete.
Reset all clients together and allow device recovery before reuse.

## Evidence

`make test-rot-nor` exercises the integrated top against a pin-level model
with two-sector banks. It checks both publication directions, partial
and complete erase and program before acknowledgement, restart while
busy, generation exhaustion, conflicting and absent records, denied
write enable, lost program, grant removal, abort and busy timeout.
`make formal-rot_nor_storage` proves that the device sees no select or
clock after reset, abort, a fault or loss of permission. `make
formal-rot_spi_nor` checks command order, completion and deselect time.

`make formal-rot_nor` checks the default address bounds, journal target,
blank check and complementary encoding under arbitrary subsets of
intended bit changes. It covers both publication directions. Neither
check qualifies a physical part. Board testing must interrupt actual
power at multiple points, inspect both records and verify a fresh boot.
