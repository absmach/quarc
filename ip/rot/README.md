# Quarc RoT source package

This is an evaluation draft of the embedded SystemVerilog root of trust.
The version, base revision, local change status and compile lists are in
`manifest.json`. Check the external archive digest against a trusted copy
before extracting. Checksums alone cannot authenticate a publisher.

## Quick start

From the extracted directory, use GNU Make 4.2 or newer, Icarus Verilog,
Verilator, diff and GNU coreutils on Linux.

```sh
sha256sum -c SHA256SUMS
make -j1 check-rot
```

The default checks run a four-source policy simulation in isolation, compare
its 25-cycle trace, exercise the three signing-anchor clients and their
shared controller, exercise policy recovery over a private NVM word port,
and lint the extended wiring. No Git checkout, firmware,
CPU submodule or network access is required.

| Configuration | Compile from the package root | Integration example |
| --- | --- | --- |
| Policy only | `-f rtl/rot/quarc_rot_v1.f` with top `quarc_rot_v1` | `tb/tb_quarc_rot.sv` |
| Managed policy | Use `-f rtl/rot/quarc_rot_managed.f` alone for the shared policy port | `docs/rot-managed.md` |
| A/B storage | Add `-f rtl/rot/quarc_rot_slots.f` alongside volatile staging | `docs/rot-slots.md` |
| Volatile staging | Add `-f rtl/rot/quarc_rot_image.f` and connect `quarc_rot_image` | `tb/tb_rot_image.sv` |
| Factory policy initialization | Use `-f rtl/rot/quarc_policy_init.f` with exclusive memory ownership | `tb/tb_policy_init.sv` |
| Combined boot | Compile `-f rtl/rot/quarc_rot_boot.f` for managed policy, NOR, slots and staging | `docs/rot-combined.md` |
| SPI NOR | Compile `-f rtl/rot/quarc_rot_flash.f -f rtl/rot/quarc_rot_nor.f` for `quarc_rot_nor_storage` | `docs/rot-nor.md` |
| Platform | Add `-f rtl/rot/quarc_rot_flash.f` to slots and `-f rtl/rot/quarc_rot_supervisor.f` to the watchdog | `docs/rot-platform.md` |
| Recovery repair | Add `-f rtl/rot/quarc_rot_repair.f` to authorize a fresh A/B installation from recovery | `docs/rot-repair.md` |
| Cold-boot fallback | Add `-f rtl/rot/quarc_rot_fallback.f` to sequence preferred and recovery boots | `docs/rot-fallback.md` |
| Trial watchdog | Add `-f rtl/rot/quarc_rot_health.f` to qualify independent health replies | `docs/rot-health.md` |
| Recovery verification | Add `-f rtl/rot/quarc_rot_recovery.f` to qualify commit evidence | `docs/rot-recovery.md` |
| Runtime OTP macro adapter | Add `-f rtl/rot/quarc_policy_otp.f` behind the floor counter | [Adapter contract](docs/policy-counter.md#runtime-macro-adapter) |
| Locked runtime with OTP floor | Add `-f rtl/rot/quarc_policy_counter.f` to managed or combined boot | [Counter contract](docs/policy-counter.md) |
| SPI F-RAM evaluation | Add `-f rtl/rot/quarc_policy_fram.f` behind the private NVM controller | [FM25V02A integration](docs/policy-fram.md) |
| Private NVM controller | Add `-f rtl/rot/quarc_policy_media.f` behind the policy word port | [Media contract](docs/policy-nvm.md#private-media-controller) |
| Policy plus protected word port | Add `-f rtl/rot/quarc_policy_nvm.f` and connect `quarc_policy_nvm` | `tb/tb_policy_nvm.sv` |
| [Retirement supervisor](docs/rot-storage.md#retirement-supervisor) | Add `-f rtl/rot/quarc_rot_maintenance.f` to signing-anchor storage | `tb/tb_rot_maintenance.sv` |
| Policy plus signing anchors | Add `-f rtl/rot/quarc_rot_storage.f` and instantiate `quarc_rot_storage` alongside the policy top | `tb/tb_rot_storage.sv` |

Read `docs/rot.md` before connecting private controls. The storage controller
binds the signing identities. The separate two-bank interface stores lifecycle
and firmware version. Keep both paths isolated from untrusted masters.
Only Locked devices can enter application execution. Debug is disabled.
The minimum version parameter defaults to 1. The clock and reset contract,
fault codes and recovery rules are in the integration guide.

## Additional evidence

Run `make -j1 prove-rot` for component safety proofs and coverage with
SymbiYosys, Yosys and Yices. Run `make -j1 rot-ecp5` for optional synthesis
and routing with Yosys, nextpnr-ecp5 and Python 3. See `docs/rot-ecp5.md`
for tool revisions and the limits of out-of-context timing.

The guides also discuss the larger Quarc repository. References to excluded
sources and full-system checks are context only. This package excludes
the optional ROM example, CPU, accelerators, board and physical storage.
The integrator supplies authenticated verifier results, memory and fetch
isolation, watchdogs, protected storage, provisioning authority and physical
validation. The tests use synthetic inputs. No production qualification
or stable interface guarantee is implied.

RTL is under CERN-OHL-P-2.0 in `LICENSE-HARDWARE`. Tests, tooling and
documentation are under Apache-2.0 in `LICENSE`. Preserve source notices.
