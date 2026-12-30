# SPDX-License-Identifier: Apache-2.0
"""Exercise the actual SPI wires with synthetic public payloads."""
import signal
import subprocess
from unittest.mock import patch

from quarc_spi import SPITransport


def pattern(size, mask=0):
    return bytes((i & 255) ^ mask for i in range(size))


def check_link(proc):
    def transfer(data):
        proc.stdin.write(f"{len(data)} {data.hex(' ')}\n")
        proc.stdin.flush()
        return bytes.fromhex(proc.stdout.readline())

    link = SPITransport(transfer, timeout=30)
    assert link.begin(pattern(32)) == pattern(1184, 165)
    assert link.challenge(pattern(1088)) == pattern(40, 165)
    signature, finish = link.authenticate(pattern(5261))
    assert len(signature) == 3309 and signature + finish == pattern(3337, 165)
    link.confirm(pattern(16))
    assert link.record(pattern(4124)) == pattern(4124, 165)


def expect(error, call):
    try:
        call()
    except error:
        return
    raise AssertionError(f"expected {error}")


def check_errors():
    for frames in ([b""], [b"\x10"+bytes(34), b"\x1f\0\0"],
                   [b"\x10"+bytes(34), b"\x12\xff\xff"],
                   [b"\x10"+bytes(34), b"\x1e\0\0", b"\x1e\0\0"],
                   [b"\x10"+bytes(34), b"\x12\x04\xa0", bytes(1187)]):
        link = SPITransport(lambda _: frames.pop(0))
        expect(OSError, lambda: link.begin(bytes(32)))
        assert not frames
        expect(RuntimeError, lambda: link.begin(bytes(32)))
    link = SPITransport(lambda data: b"\x10"+bytes(34) if len(data)>3 else b"\x11\0\0")
    expect(ValueError, lambda: link.record(bytes(4125)))
    with patch("quarc_spi.monotonic", side_effect=[0, 0, 0, 1, 1, 3]):
        expect(TimeoutError, lambda: link.begin(bytes(32)))


if __name__ == "__main__":
    def timeout(*_):
        raise TimeoutError("SPI simulation stalled")

    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(90)
    check_errors()
    with subprocess.Popen(["vvp", "build/se-spi.vvp", "+host"], text=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            check_link(process)
            process.stdin.close()
            assert process.wait(timeout=5) == 0
        finally:
            if process.poll() is None:
                process.kill()
    print("PASS Python SPI adapter and RTL framing for all five exchanges")
