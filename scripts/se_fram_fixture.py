# SPDX-License-Identifier: Apache-2.0
"""Generate the ULX3S lab F-RAM fixture offline. Never access a device."""
from pathlib import Path


def codeword(address, data):
    payload = (address << 32 | data) ^ ((1 << 35) - 1)
    positions = [p for p in range(1, 42) if p & (p - 1)]
    parity = 0
    for bit, position in enumerate(positions):
        if payload & (1 << bit):
            parity ^= position
    word = (parity << 35) | payload
    word |= (word.bit_count() & 1) << 41
    return (word ^ ((1 << 48) - 1)).to_bytes(6, "big")


def fixture():
    image = bytearray([0xff] * 48)
    locked = (2 << 32) | 1
    record = (locked ^ ((1 << 34) - 1)) << 34 | locked
    for address in range(3):
        data = (record >> (address * 32)) & 0xffffffff
        image[8 * address:8 * address + 6] = codeword(address, data)
    return image


if __name__ == "__main__":
    data = fixture()
    Path("build/se-fram.bin").write_bytes(data)
    Path("build/se-fram.mem").write_text("".join(f"{b:02x}\n" for b in data), encoding="ascii")
