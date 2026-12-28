# ULX3S raw noise capture

The [characterization image](../../boards/ulx3s_entropy.sv) streams
unconditioned samples continuously. Use a dedicated test board. Keep
the UART path out of every image that handles keys. The only top-level
ports are the 25 MHz clock, UART TX and three LEDs. There is no host
command interface, CPU, key store or generator.

## Build and capture

```sh
make -j1 test-ulx3s-entropy SIM=icarus
make -j1 test-ulx3s-entropy SIM=verilator
make -j1 bitstream-ulx3s-entropy
```

The bitstream is `build/ulx3s-entropy.bit` for the ECP5-85K ULX3S.
After loading it on the lab board, close other serial readers. Use
the board's FTDI device and a new recording directory on Linux.

```sh
python3 scripts/entropy_capture.py --device /dev/ttyUSB0 build/run01
python3 scripts/entropy_capture.py --input build/run01/frames.bin build/replay01
```

The [reader](../../scripts/entropy_capture.py) uses Python's standard
library. It requests 1,000,000 baud, 8N1 with no flow control.
The default 1,024 frames hold 1,048,576 samples, about 2.68 seconds
at 390,625 samples/s. Set `--frames N` for a different length, including
on replay. The LED low bit indicates active capture, the middle bit
tracks bit 7 of the frame counter, and the high bit signals overrun.
An overrun stops transmission until reconfiguration.

The reader aligns to the first QEN1 header on a live stream. A recording
can start well after power-up. Check `first_sequence` before using it
for startup analysis. The reader rejects timeouts, missing or duplicated
frames, framing errors, CRC failures and truncated input. It never
resynchronizes inside a recording. Offline input must start on a header
and match the exact requested length. Use a new directory after an error.

| File | Contents |
|---|---|
| `frames.bin` | Complete validated frames in wire order |
| `samples.bin` | One byte per sample, value 0 or 1, earliest first |
| `summary.json` | First sequence, counts, longest run, transitions, threshold flags and SHA-256 of the unpacked samples |

Exit 1 indicates a capture or file error. Exit 2 retains the recording
and flags a crossed health threshold. Exit 0 means the recording
completed without crossing either threshold. Even a perfectly predictable
alternating sequence can return 0. No exit code establishes entropy.

## Sampling and transport

The fixture uses the [eight-ring source](../../rtl/noise_source.sv)
and matches the two-register synchronizer and 64-clock interval of
[the TRNG](../../rtl/trng.sv). It retains startup samples and continues
through stuck and biased intervals. Two alternating buffers allow UART
transmission without stopping sampling. Each 140-byte frame contains
ASCII `QEN1`, a 32-bit little-endian sequence starting at zero, 128 bytes
of samples with the oldest bit first, then a little-endian CRC-32
computed by the same convention as Python `zlib.crc32` over the first
136 bytes. Sequence numbers wrap modulo 2³². CRC detects transmission
errors and provides no authentication.

The offline checks mirror the current RTL thresholds of 61 consecutive
equal samples and 810 matches to the first bit in a 1,024-sample
window. Runs span frame boundaries within the recording. Keep all
records, including alarms. Record board serial, bitstream hash, supply,
temperature, startup conditions and capture time alongside each run.
Different placement, switching activity and power conditions can change
the source. Evaluate the intended product configuration separately.

## Evidence and limits

Both simulators decoded 4,096 samples through the UART pin and matched
the independently sampled history, including a forced stuck window.
Host tests cover partial reads, serial configuration via a pseudo-terminal,
invalid frames and threshold boundaries. The [netlist check](../../scripts/check_entropy_rings.py)
verified eight distinct loops with 52 LUT outputs. The seed 1 board
route at speed grade 6 reported 92.93 MHz and +29.24 ns at 25 MHz,
473 COMB, 142 FF and one BRAM. Timing excludes the intentional
asynchronous loops. These results establish neither physical oscillation
nor the entropy rate. Physical capture and qualification remain open.
