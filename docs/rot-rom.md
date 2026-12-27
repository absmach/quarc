# Optional RoT reference verifier

This example connects an [RV32IMC verifier](../fw/rot-rom/src/main.rs)
to the [private verdict inputs](rot.md#integration-contract) through a
[SystemVerilog response port](../rtl/rot/quarc_rom_response.sv). The four
policy sources have no dependency on this example. The signed descriptor,
memory map and instruction set are local fixture choices. A product supplies
its own trusted verifier, provisioning process and firmware format.

## Run the example

Use Rust with Cargo, Python with venv, Icarus and Verilator. The optional
live simulation also needs the Ibex submodule, sv2v and a C++ toolchain.
Select an available core in place of CPU 0.

```sh
rustup target add riscv32imc-unknown-none-elf
python3 -m venv build/rot-env
build/rot-env/bin/python -m pip install -r fw/rot-rom/requirements.txt
taskset -c 0 make -j1 test-rot-rom
taskset -c 0 make -j1 test-rot-rom-ibex
```

The [emulator](../tb/test_rot_rom.py) executes the linked firmware and
records the actual output stores. Twelve cases cover approval, signature
corruption, revoked and mismatched keys, source permissions, rollback,
length, target, digest, payload and version changes. The [RTL test](../tb/tb_rot_rom.sv)
replays these writes and checks denial on partial, untrusted, out-of-order,
interrupted and stale responses. The optional [Ibex model](../tb/rot_rom_cpu.sv)
executes the same ROM against the [locked image RAM](rot-image.md).
The bench streams 64 words and supplies the captured length and source
to the verifier. It checks a valid image, a corrupted signature and a
payload with one changed bit. After each decision the bench requests an
instruction word from the window. Only trial approval permits that read.
The synthetic payload never executes in this test. The [signed trial boot](rot-boot.md)
uses a separate executable image and checks a store by the application. The
[update test](rot-recovery.md) replays verifier responses through
confirmation and cold policy recovery with `make test-rot-update`.

## Synthetic input contract

| Address | Fixture contents |
| --- | --- |
| `0x10000000` | 32 KiB ROM with Ibex entry at offset 128 |
| `0x20000000` | 16 KiB private stack growing downward from the end |
| `0x30000000` | Immutable 168-byte snapshot for this attempt |
| `0x30010000` | Locked read-only window of up to 4096 words |
| `0x40000000` | Ordered full-word response writes |

The snapshot starts with six little-endian 32-bit fields in order.
They hold attempt ID, source index, measured word count, security floor,
allowed source mask and revocation flag. A trusted 32-byte raw Ed25519
public key and 32-byte SHA-256 measurement follow. The final 80 bytes
contain an untrusted 16-byte descriptor and a 64-byte signature.

The signed message concatenates ASCII `Quarc RoT example v1`, one zero byte,
the descriptor and the measurement in digest order. The descriptor contains
four little-endian 32-bit values for target, permitted source mask, word
count and security version. Target 1 denotes a single fixed region with
entry at its base. Source indices 0 through 2 select bits in both masks.
The test data consists of bytes 0 through 255 in order. Only the public key
and signature are retained. The firmware hashes the locked words with
`sha2` and uses `ed25519-dalek` strict verification.

Write attempt, source, authenticated version and eight little-endian digest
words at offsets 4 through 44. Version zero indicates failure. A final write
at offset zero conveys approval (1) or denial (2). The bridge maps the first
digest byte to bits 255 through 248 and combines signature and key approval.
The policy block independently compares the echoed identity.

## Evidence and limits

The release build used 27,696 ROM bytes. The largest observed stack
watermark was 8,636 bytes. With slow multiplication and the locked image
window, the simulated Ibex approved the 256-byte example in 21,684,876
cycles. It rejected a corrupted signature in 21,681,397 cycles and a
changed image in 33,213 cycles. These counts run from verifier entry to
verdict and exclude loading. Only the approved case permitted the test
fetch. Budget independent verification and total boot deadlines
using maximum image sizes, realistic bus contention and fault handling.

The verifier-only fixture supplies trusted master identity, valid policy, expected
digest and the PMP lock signal. The live instance obtains the RAM lock
from the image window. The separate [handoff build](rot-boot.md) programs
and checks PMP on Ibex. Physical isolation still needs validation. Protect
the snapshot and code mapping, restrict the response port to immutable
code, flush pending writes on abort and erase scratch on exit. Production
integration must enforce execution bounds, retry limits, watchdogs,
independent health checks and durable recovery.
