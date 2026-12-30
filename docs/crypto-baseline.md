# Quarc Crypto v0.1 evaluation baseline

On 30 December 2026 the board-independent Crypto integration baseline
was set at commit `416f1db60be408ba8e9339c5f8ac611141f3b009`.
SE development can proceed against these interfaces. Keep the two
archive identifiers at `0.1.0-draft.1`. The milestone carries no release
tag, certification, production approval or guarantee of wire compatibility.

The Ibex APB service below is the historical baseline retained for SE.
The current embedded APB core uses [hardware dispatch](crypto-core.md).
Use [the new package targets](crypto-package.md) on current main.
The reproduction commands below apply to the pinned baseline.

## Integration boundary

| Profile | Interface frozen for SE evaluation | Evidence and limits |
| --- | --- | --- |
| [APB service](crypto-mailbox.md) | `quarc_top` with `QUARC_CRYPTO`, APB4 public transfers, grant, abort, slot mask and IRQ | Private Ibex, PMP, measured ROM and ML-KEM. A trusted fabric supplies caller authority. |
| [Authenticated channel](channel.md) | `quarc_channel_service`, QuarcH02 byte order, transcript labels, confirmation, application records and revocation | Independent of Ibex. The assembled channel with watchdog routed at 28.69 MHz on ECP5-85K out of context. Test enrollment and entropy remain synthetic. |
| [Host](channel.md#experimental-python-host) | Python session client and blocking transport adapter | Public-port simulation, including mutual confirmation and encrypted application traffic. The simulation bridge is not a wire protocol. |
| [Managed signing](managed-sign.md) and [persistent KEM](key-record.md) | Keep the existing service and storage contracts as integration references | These profiles have separate evidence. The channel's volatile signer still requires durable enrollment. |

Keep key material behind private ports and preserve caller ownership,
same-cycle output suppression, clocked cleanup and nonce consumption.
Any incompatible change needs a profile revision, matching negative
tests and a migration decision. Continue safety fixes and regression
testing on the shared IP. Reproduce earlier measurements from the pinned
revision. Do not combine separate utilization or timing results into a
whole-chip claim.

## Reproduction

Use the [development tools](guides/development.md) and
[package prerequisites](crypto-package.md) in a checkout of the baseline.
Pin Ibex to `38c070939183cc10940b66c8e9e04eeca6b65470`.
Run the following with one Make worker.

```sh
make -j1 test-crypto-mailbox test-ulx3s-crypto test-crypto-soc
make -j1 test-crypto-driver test-crypto-driver-soc
make -j1 test-crypto-package test-channel-package
(cd build/dist && sha256sum -c quarc-{crypto,channel}-0.1.0-draft.1.tar.gz.sha256)
```

The archive manifest records the checkout revision and whether inputs
were modified. The archive digest therefore changes when built from a
later commit. The SoC regression used the existing service ROM with
SHA-256 `570e799634d7cc030e0f3f725e21f2208c23ffc83933c8b0049d9cbbbc6fa7ca`
over `fw/boot_crypto.hex`. The package tests check fresh extractions.
The channel run includes nine control proofs, host tests, a live
exchange and eight deterministic scenarios. FPGA routing is a separate
[reproduction target](channel.md#ecp5-integration-measurements).

## Baseline results

All checks above passed on 30 December 2026. The ULX3S simulation
completed the normal path in 1,254,254 clocks and passed four failure
cases. The C driver with Ibex completed in 2,479,321 clocks. Both
archive manifests reported `modified_inputs: false`.

| Archive | SHA-256 |
| --- | --- |
| `quarc-crypto-0.1.0-draft.1.tar.gz` | `ec7a64f2c878a6076043409f45f3143367b3559c3644d256dffa62204987b3a7` |
| `quarc-channel-0.1.0-draft.1.tar.gz` | `7c46fdc4bf4d948ff0eaddacb6fcb4e421a071aca7c8c443926c08acd2566e3a` |

## Remaining qualification

* Independent review of the experimental hybrid protocol, key lifetimes,
  failure handling and the shared hardware trust assumptions.
* Real entropy measurements, conditioning and generator qualification.
  Exercise physical reset, fault injection, erasure and leakage behavior.
* Protected OTP and NVM, trusted identity provisioning and retirement,
  recovery across actual power interruption and lifecycle transitions.
* Complete SE isolation, board timing and testing, followed by ASIC
  implementation evidence. The packaged service and the standalone
  channel have not been combined into one production configuration.
