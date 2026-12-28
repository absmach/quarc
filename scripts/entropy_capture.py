#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Capture QEN1 diagnostic UART frames from a standalone ULX3S image."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import select
import sys
import zlib

MAGIC = b"QEN1"
SIZE = 140
BITS = tuple(bytes(int(b) for b in f"{x:08b}") for x in range(256))


@contextmanager
def serial_reader(device):
    import termios
    import tty
    with open(device, "rb", buffering=0) as port:
        fd = port.fileno()
        original = termios.tcgetattr(fd)
        try:
            tty.setraw(fd)
            cfg = termios.tcgetattr(fd)
            cfg[2] = termios.CS8 | termios.CLOCAL | termios.CREAD
            cfg[4] = cfg[5] = termios.B1000000
            termios.tcsetattr(fd, termios.TCSAFLUSH, cfg)

            def read(n):
                if not select.select([fd], [], [], 2)[0]:
                    raise TimeoutError("no UART data for two seconds")
                return os.read(fd, n)

            yield read
        finally:
            termios.tcsetattr(fd, termios.TCSANOW, original)


def capture(read, frames, sync=False):
    """Align once on a live stream. Never skip errors after synchronization."""
    def exact(n):
        buf = bytearray()
        while len(buf) < n:
            portion = read(n - len(buf))
            if not portion:
                raise ValueError("truncated stream")
            buf.extend(portion)
        return buf

    head = exact(4)
    if sync:
        for _ in range(SIZE):
            if head == MAGIC:
                break
            head = head[1:] + exact(1)
    raw = bytearray()
    samples = bytearray()
    for i in range(frames):
        frame = head + exact(SIZE - 4) if i == 0 else exact(SIZE)
        if frame[:4] != MAGIC or zlib.crc32(frame[:-4]) != int.from_bytes(frame[-4:], "little"):
            raise ValueError(f"framing or CRC error at frame {i}")
        number = int.from_bytes(frame[4:8], "little")
        if i == 0:
            first = number
        if number != (first + i) % (1 << 32):
            raise ValueError(f"sequence discontinuity at frame {i}")
        raw.extend(frame)
        for octet in frame[8:-4]:
            samples.extend(BITS[octet])
    return first, raw, samples


def report(first, samples):
    longest = run = transitions = flagged = 0
    prev = None
    for bit in samples:
        if bit != prev:
            transitions += int(prev is not None)
            run = 0
        prev = bit
        run += 1
        longest = max(longest, run)
    for pos in range(0, len(samples), 1024):
        window = samples[pos:pos+1024]
        flagged += window.count(window[0]) >= 810
    return dict(first_sequence=first, frames=len(samples)//1024, samples=len(samples),
                ones=sum(samples), transitions=transitions, longest_run=longest,
                rct_alarm=longest >= 61, apt_alarm_windows=flagged,
                samples_sha256=hashlib.sha256(samples).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--device", help="Linux serial device, 1 Mbaud 8N1")
    source.add_argument("--input", type=Path, help="aligned QEN1 recording")
    parser.add_argument("--frames", type=int, default=1024)
    parser.add_argument("out", type=Path, help="new directory for the recording")
    args = parser.parse_args()
    if args.frames < 1:
        parser.error("frames must be positive")
    if args.out.exists():
        parser.error("choose a new output directory")
    if args.device:
        with serial_reader(args.device) as read:
            first, wire, samples = capture(read, args.frames, sync=True)
    else:
        with args.input.open("rb") as src:
            first, wire, samples = capture(src.read, args.frames)
            if src.read(1):
                raise ValueError("extra data after requested recording")
    stats = report(first, samples)
    text = json.dumps(stats, indent=2)
    args.out.mkdir()
    (args.out / "frames.bin").write_bytes(wire)
    (args.out / "samples.bin").write_bytes(samples)
    (args.out / "summary.json").write_text(text + "\n")
    print(text)
    if stats["rct_alarm"] or stats["apt_alarm_windows"]:
        print("Health threshold crossed. Raw samples retained.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as exc:
        sys.exit(f"capture failed: {exc}")
