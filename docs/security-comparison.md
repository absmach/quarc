# Quarc security review against TROPIC01 and OpenTitan

Keep Ibex and locked memory protection. Quarc can test firmware and accelerators
on an FPGA today. It cannot yet protect a production private key from compromised
firmware. A CPU that can read both shares of a key can reconstruct it even
when every PMP entry is locked.

## What the public designs implement

| Control | Quarc SoC today | TROPIC01 public RTL | OpenTitan Earl Grey design |
| --- | --- | --- | --- |
| CPU | Ibex v2.1.0, single core | SecureIbex with lockstep | SecureIbex with lockstep |
| CPU access checks | 16 PMP regions, locked at boot, MMWP and MML | Ibex PMP disabled | 16-region ePMP in RV32I mode |
| Memory integrity | Fixed ROM checked against SHA3-256 pin before execution. RAM unprotected, CPU integrity inputs tied low | CPU memory ECC with limits on partial writes | SRAM ECC and scrambling, ROM digest check |
| Key handling | Private ML-KEM engine and volatile slots. Separate C reference uses CPU RAM | Key Distribution Block and dedicated key bus to crypto modules | Hardware key sideload to selected engines |
| CPU fault handling | Major alert outputs unconnected | CPU subsystem exports major alerts | Hardware alerts feed escalation logic |

TROPIC01 sources at commit `740953d` include the
[CPU settings](https://github.com/tropicsquare/tropic01-rtl/blob/740953d080f6d06b59f0632262ab7590bf226e30/rtl/cpuss_rtl/cpuss_pkg.sv#L17-L37),
[Ibex wiring](https://github.com/tropicsquare/tropic01-rtl/blob/740953d080f6d06b59f0632262ab7590bf226e30/rtl/cpuss_rtl/cpuss_top.sv#L241-L319),
[CPU memory specification](https://github.com/tropicsquare/tropic01-rtl/blob/740953d080f6d06b59f0632262ab7590bf226e30/doc/subsystems/ODS_CPUSS_design_spec_1v1.pdf)
and [key distribution specification](https://github.com/tropicsquare/tropic01-rtl/blob/740953d080f6d06b59f0632262ab7590bf226e30/doc/subsystems/ODS_KDB_design_spec_1v1.pdf).
The region count parameter has no effect when PMP is disabled. Other hardware
restricts access to specific resources. Section 20.4 of the
[functional specification](https://github.com/tropicsquare/tropic01-rtl/blob/740953d080f6d06b59f0632262ab7590bf226e30/doc/chip_top/ODS_TR01_func.pdf)
describes hardwired permissions for flash and OTP plus command-specific
mailbox permissions. The CPU specification permits executing from data RAM.
The documents do not give a rationale for disabling PMP. Quarc retains both
locked CPU access checks and independent hardware enforcement at the slots.

OpenTitan sources include the [Earl Grey design](https://opentitan.org/book/hw/top_earlgrey/doc/design/index.html),
[key handling API](https://opentitan.org/book/doc/security/cryptolib/cryptolib_api.html)
and [alert handler](https://opentitan.org/book/hw/ip/alert_handler/).
The comparison covers published designs. It makes no claim about every
silicon revision or certification.

## Priorities before using real keys

1. **Authorize key operations.** Replace the prototype's fixed slot
   provisioning mask with per-request authorization alongside lifecycle checks. Verify isolation
   across the [engine and enforcer](key-slots.md), including during resets
   and aborts. Evaluate the complete datapath for physical leakage.
2. **Harden the CPU and memory together.** Integrate the pinned Ibex
   `opentitan` configuration with real integrity bits, protected storage,
   cache key provisioning and a hardware alert response. Preserve protection
   across byte writes. Test that a fatal alert blocks further key operations
   and triggers cleanup even if firmware stalls. Measure FPGA area and timing
   separately from the current single-core build.
3. **Establish trust at startup.** Protect the FPGA configuration and ROM pin,
   qualify the physical entropy source, and enforce lifecycle and debug
   restrictions. Authenticate any updatable code and enforce rollback
   policy before granting execution. Validate these controls on hardware.

## Current checks

- `make test-policy-soc` checks the [retained policy](policy-store.md) on
  both sides of the firmware commit point. The FPGA model loses that
  record on power loss or reconfiguration.
- `make test-boot-fail-soc` checks that changes to the first ROM word,
  final padding word or version stop instruction fetch. A matching image
  below the minimum version must also halt.

- `make test-bus` tests the decoder independently of PMP, including fetches
  at the ROM boundary, denied key accesses, MMIO aliases and unused pages.
- `make test-pmp-soc` boots Ibex, checks fault causes and locked registers,
  and monitors whether forbidden data requests reach the bus.
- `make test-boot-soc` checks that the default ROM reaches the banner after
  PMP configuration and readback.

These simulations cover access control. They cannot establish resistance to
physical faults or side-channel leakage.
