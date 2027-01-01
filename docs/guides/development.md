# Simulation and FPGA development

Start with the [quick start](../../README.md#quick-start) to clone Quarc.
Run commands from the repository root. Choose the tests for your toolchain.

## Tools

CI and local runs should use the same pinned tools:

```bash
scripts/get_oss_cad.sh ~/.local/share/quarc-tools # Verilator, Icarus, Yosys, sby, nextpnr
scripts/get_sv2v.sh ~/.local/bin
export PATH=~/.local/share/quarc-tools/oss-cad-suite/bin:$PATH
```

Ibex is used exactly as released. `make check-ibex` fails if the checkout
or any build uses a modified copy.

## RTL tests

```bash
# Unit tests and lint require Verilator, Python 3 and a C++ compiler
make -j4 test
make lint

# The Icarus tests require iverilog and sv2v
make -j4 test SIM=icarus
```

## Firmware and private engine tests

```bash
# Firmware on the simulated SoC needs sv2v and a RISC-V GCC
make test-kem-private
make test-policy-soc CROSS=riscv64-unknown-elf-
make test-boot-fail-soc CROSS=riscv64-unknown-elf-
make test-mlkem-soc CROSS=riscv64-unknown-elf-
make test-crypto-soc CROSS=riscv64-unknown-elf-
make test-soc CROSS=riscv64-unknown-elf-
```

## Formal checks and FPGA builds

```bash
# Formal proofs require sby, yices, sv2v and the pinned Ibex submodule
make formal
make sim      # full SoC simulation
make synth    # synthesis + LUT report
make bitstream CROSS=riscv64-unknown-elf-  # ULX3S ECP5-85K, no programming
make test-ulx3s-crypto CROSS=riscv64-unknown-elf-  # board loopback in simulation
```

The ULX3S build uses the default boot ROM and the 25 MHz board oscillator.
It requires nextpnr-ecp5 and ecppack in addition to the synthesis tools.
Check the final routed frequency in `build/pnr.json` or `build/pnr.log`.
The earlier placement estimate can differ substantially. A successful build
produces `build/quarc.bit` and `build/quarc.svf`.

The [standalone SE F-RAM profile](ulx3s-policy.md) has a separate bitstream,
dedicated SPI pins and a volatile OTP model for testing policy publication.

To bring up real hardware, follow [Guide 1](beaglev-fire-bringup.md).
