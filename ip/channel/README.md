# Quarc Crypto authenticated channel

This evaluation archive contains a CPU-independent SystemVerilog service
and both live and deterministic software peers for the experimental QuarcH02 profile.
Use only public test data. The profile requires independent review and
hardware qualification. It has no production identity or physical entropy source.

Read the [integration contract](docs/channel.md) before connecting the service.
The top is `quarc_channel_service`. From the extracted root, supply
`rtl/crypto/quarc_channel_service.f` to a SystemVerilog compiler with
file-list support. Preserve the two defines, source order, include directory
and relative path to `rtl/crypto/mldsa_zetas.mem`. Keep the clock running
during erasure. No CPU, firmware or external RTL checkout is required.

## Offline checks

Verify the archive against a trusted digest before extraction. Inside the
extracted directory run

```sh
sha256sum --quiet -c SHA256SUMS
make -j1 lint-channel-service
make -j1 check-channel-host
make -j1 check-channel-peer
make -j1 prove-channel-service
```

Use GNU Make 4.3 or later, Python with cryptography (tested with 51.0.1),
Verilator and a C++ compiler. The proofs use SymbiYosys, Yosys and Yices.
The live Python host runs on a Unix system with pipes and a timeout.
It uses only the public enrollment and channel ports to verify a fresh
exchange. The separate deterministic simulation regenerates KEM test
inputs locally. The software peer
verifies the captured device signatures against the bundled public fixture
and authenticates the encrypted application reply to `ping`.
Keep all generated test material isolated from deployed devices.

For out-of-context ECP5 timing install sv2v, Yosys and nextpnr-ecp5.
Run `make -j1 area-channel-service path-channel-service timing-channel-service`.
Placement and routing use two threads. Allow extra time and memory for this
optional step. Board I/O, provisioning and host command authorization are
outside the archive.
