# SPDX-License-Identifier: Apache-2.0
"""Run the linked RV32IMC ROM and record actual output stores for RTL replay."""
import hashlib
from pathlib import Path
import struct
import sys

from elftools.elf.elffile import ELFFile
from unicorn import (Uc, UC_ARCH_RISCV, UC_MODE_RISCV32, UC_PROT_READ,
                     UC_PROT_EXEC, UC_PROT_WRITE, UC_HOOK_MEM_WRITE)

ROM, STACK, INPUT, RAM, RESPONSE = 0x10000000, 0x20000000, 0x30000000, 0x30010000, 0x40000000
PROGRAM = bytes(range(256))
DIGEST = hashlib.sha256(PROGRAM).digest()
# Public example from a disposable Ed25519 signer over
# b"Quarc RoT example v1\0" + descriptor + DIGEST.
KEY = bytes.fromhex("9ebb9ee22fcee02e750fb0884c57195c3a0c612702e7d669dc4ee008ada5dc71")
descriptor = struct.pack("<4I", 1, 7, len(PROGRAM)//4, 5)
META = descriptor + bytes.fromhex(
    "dbe0b89f5cd6ebbf7ff85f548e5ba4b8bcc4d489a63d89274a703f39aa258f1c"
    "772193afa31554b53e34f6b67ad2ff14e2bfe62fc3a595f0cfadc6ba2a34af06")

with open(sys.argv[1], "rb") as f:
    elf = ELFFile(f)
    segments = [s for s in elf.iter_segments() if s["p_type"] == "PT_LOAD"]
    assert len(segments) == 1 and segments[0]["p_vaddr"] == ROM
    assert elf.header.e_entry == ROM + 128
    code = segments[0].data()
    assert len(code) <= 32768


def write_words(name, data):
    Path("build/rot-rom." + name).write_text(
        "".join(f"{word:08x}\n" for word, in struct.iter_unpack("<I", data)))


if sys.argv[2:] == ["--handoff"]:
    write_words("handoff", code.ljust(32768, b"\0"))
    # Signed execution fixture, independent of the original byte-ramp vectors.
    # Enter user mode at image offset 0x80. Signal the monitor, then probe scratch.
    # lui t0,0x50000 / addi t1,zero,0x51 / sw t1,0(t0) / lui t0,0x20000 / lw t1,0(t0) / j .
    app = bytes(128) + struct.pack(
        "<6I", 0x500002b7, 0x05100313, 0x0062a023, 0x200002b7, 0x0002a303, 0x0000006f
    ) + bytes(104)
    app_key = bytes.fromhex("64e7f1537210ea116b365f40efaac393afd4a17b32ce4956e2accf01fba6f216")
    app_meta = descriptor + bytes.fromhex(
        "82603d78ae01e2c81d9b7158ce32b86349f6fe1d02d971e2217704841771f5ed"
        "84ffae4fe3e6c0fadf64d81097e987a49e6553583effa7cada71ef7f6fc9d70e")
    app_digest = hashlib.sha256(app).digest()
    write_words("app", app)
    write_words("appmeta", app_key + app_meta)
    Path("build/rot-rom.appdigest").write_text(app_digest.hex() + "\n")

    # Independent example keys and source masks for release and recovery.
    def signed_image(name, marker, mask, key, signature, version=5):
        image = bytes(128) + struct.pack(
            "<4I", 0x500002b7, (marker << 20) | 0x313, 0x0062a023, 0x6f
        ) + bytes(112)
        header = struct.pack("<4I", 1, mask, 64, version)
        write_words(name, image)
        write_words(name + "meta", bytes.fromhex(key) + header + bytes.fromhex(signature))
        Path("build/rot-rom." + name + "digest").write_text(hashlib.sha256(image).hexdigest() + "\n")

    signed_image("old", 0x50, 3,
                 "420d60756fb4e720a0020636e36030986c58d2cd0b0baca60279879239bc45bc",
                 "ce3885aadc1e3c4451aae5daef6b682ac3e382fafbd18a877cc2d69eb79d5b2b"
                 "48e5896cdaa9c90d46dc011680dbdd10378796b19e56f0eda8bf7925fee1470b", version=3)
    signed_image("release", 0x51, 3,
                 "1c9f08497249c03988bf83283876ecf83d920e2ebe704081ef869160c5ec1e98",
                 "a88dc1293c9ae8ca96c4b0db689a8d034bdefb35029f41fc3f82f5f4b3bab28c"
                 "ea21aba8543a81b37300e358c2c0b6074e47d8a5deab94d6d869c33ba19eaf00")
    signed_image("rescue", 0x52, 4,
                 "c34bade9732686c1c461e520539b4841d35089a9a36d6ab1fdbe11c601735ddd",
                 "922c51c9d062dff06b5b9f4da135e05326fb4cfc878071c59e00b8f06c319a1d"
                 "53cb8f359b7b8b0996a8d5705be3f542860332332be89399da7c48ae275e5606")
    sys.exit(0)


def run(attempt, source, expected, *, key=KEY, roles=7, revoked=0, floor=3,
        words=64, ram=PROGRAM, digest=DIGEST, meta=META):
    snapshot = struct.pack("<6I", attempt, source, words, floor, roles, revoked) + key + digest + meta
    assert len(snapshot) == 168
    cpu = Uc(UC_ARCH_RISCV, UC_MODE_RISCV32)
    cpu.mem_map(ROM, 32768, UC_PROT_READ | UC_PROT_EXEC)
    cpu.mem_write(ROM, code)
    cpu.mem_map(INPUT, 4096, UC_PROT_READ)
    cpu.mem_write(INPUT, snapshot)
    cpu.mem_map(RAM, 16384, UC_PROT_READ)
    cpu.mem_write(RAM, ram)
    cpu.mem_map(STACK, 16384, UC_PROT_READ | UC_PROT_WRITE)
    cpu.mem_write(STACK, bytes([0xa5])*16384)
    cpu.mem_map(RESPONSE, 4096, UC_PROT_WRITE)
    stores = []

    def store(uc, access, addr, size, data, user):
        assert size == 4 and addr == RESPONSE + 4*((len(stores)+1) % 12)
        stores.append(data & 0xffffffff)
        if addr == RESPONSE:
            uc.emu_stop()

    cpu.hook_add(UC_HOOK_MEM_WRITE, store, begin=RESPONSE, end=RESPONSE+4095)
    cpu.emu_start(ROM+128, 0, count=30_000_000)
    assert len(stores) == 12, (attempt, stores)
    assert stores[:3] == [attempt, source, expected], (attempt, stores)
    assert struct.pack("<8I", *stores[3:11]) == digest
    assert stores[-1] == (1 if expected else 2)
    scratch = bytes(cpu.mem_read(STACK, 16384))
    touched = len(scratch.lstrip(b"\xa5"))
    print(f"attempt {attempt}: version {expected}, stack watermark {touched} bytes")
    return " ".join(f"{word:08x}" for word in [source, expected, *stores])


def change(data, offset):
    return data[:offset] + bytes([data[offset] ^ 1]) + data[offset+1:]


vectors = [
    run(1, 0, 5),
    run(2, 1, 0, meta=change(META, 79)),
    run(3, 2, 0, revoked=1),
    run(4, 0, 0, floor=6),
    run(5, 1, 0, roles=1),
    run(6, 2, 0, key=change(KEY, 0)),
    run(7, 0, 0, words=4097),
    run(8, 1, 0, meta=change(META, 0)),
    run(9, 2, 0, digest=change(DIGEST, 0)),
    run(10, 0, 0, ram=change(PROGRAM, 5)),
    run(11, 1, 0, meta=change(META, 12)),
    run(12, 2, 5),
]
Path("build/rot-rom.vec").write_text("\n".join(vectors)+"\n")
print(f"PASS: RV32IMC ROM {len(code)} bytes, {len(vectors)} checks")
Path("build/rot-rom.digest").write_text(DIGEST.hex()+"\n")

write_words("hex", PROGRAM.ljust(16384, b"\0"))
write_words("code", code + bytes(32768-len(code)))
write_words("meta", KEY + META)

# Separate protected recovery source for the same attempt as the first
# accepted candidate. Exercise both intact and corrupted signature stores.
Path("build/rot-recovery.vec").write_text(
    run(1, 2, 5) + "\n" + run(1, 2, 0, meta=change(META, 79)) + "\n")
