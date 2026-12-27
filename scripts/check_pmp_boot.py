# SPDX-License-Identifier: Apache-2.0
"""Check the RV32IMC Crypto ROM prefix from reset entry to the first store.

Accept only the constant loads, CSR operations and conditional exits used by
PMP_LOCK. Each mismatch must reach the WFI loop. Unknown instructions fail.
"""
import sys
from pathlib import Path


def signed(value, bits):
    sign = 1 << (bits - 1)
    return (value ^ sign) - sign


def check(image, setup):
    pc = 0x80
    regs = {0: 0}

    def require(ok, reason):
        if not ok:
            raise ValueError(f"ROM offset {pc:#x}: {reason}")

    def fetch():
        nonlocal pc
        require(pc + 4 <= len(image), "truncated boot prefix")
        word = int.from_bytes(image[pc:pc+4], "little")
        size = 4 if word & 3 == 3 else 2
        pc += size
        return word if size == 4 else word & 0xffff

    def after_constants():
        # Decode only writes to t0/t1. Track unknown register values by
        # removing them, so a CSR read cannot double as a known immediate.
        while True:
            ins = fetch()
            if ins & 3 == 1:
                rd = (ins >> 7) & 31
                imm = signed(((ins >> 7) & 32) | ((ins >> 2) & 31), 6)
                kind = ins >> 13
                if kind == 3 and imm:  # C.LUI
                    value = imm << 12
                elif kind == 2:  # C.LI
                    value = imm
                elif kind == 0 and rd in regs:  # C.ADDI
                    value = regs[rd] + imm
                else:
                    return ins
            elif ins & 0x7f == 0x37:  # LUI
                rd, value = (ins >> 7) & 31, ins & ~0xfff
            elif ins & 0x707f == 0x13:  # ADDI
                rd, rs = (ins >> 7) & 31, (ins >> 15) & 31
                require(rs in regs, "unknown ADDI source")
                value = regs[rs] + signed(ins >> 20, 12)
            else:
                return ins
            require(rd in (5, 6), "unexpected register")
            regs[rd] = value & 0xffffffff

    require(len(setup) == 11, "expected 11 PMP transactions")
    for csr, expected in setup:
        ins = after_constants()
        require(ins >> 20 == csr and ins & 0x7fff in (0x1073, 0x5073),
                "expected CSRW or CSRWI")
        src = (ins >> 15) & 31
        value = src if ins & 0x4000 else regs.get(src)
        require(value == expected, f"wrong write to CSR {csr:#x}")

    for csr, expected in setup:
        require(fetch() == (csr << 20 | 0x22f3), f"missing CSR {csr:#x} read into t0")
        regs.pop(5, None)
        ins = after_constants()
        require(5 not in regs and regs.get(6) == expected, "incorrect readback operands")
        require(ins & 0x1fff07f == 0x00629063, "expected BNE t0,t1")
        offset = ((ins >> 31) << 12 | ((ins >> 7) & 1) << 11 |
                  ((ins >> 25) & 63) << 5 | ((ins >> 8) & 15) << 1)
        target = pc - 4 + signed(offset, 13)
        require(0 <= target < len(image) and image[target:target+4] == bytes.fromhex("73005010")
                and (image[target+4:target+6] == bytes.fromhex("f5bf") or
                     image[target+4:target+8] == bytes.fromhex("6ff0dfff")),
                "readback mismatch does not halt")

    require(after_constants() == 0x0062a423 and regs.get(5) == 0x10000700
            and regs.get(6) == 0x51415243, "expected boot confirmation store")
    return pc - 4


if __name__ == "__main__":
    rom, trace = map(Path, sys.argv[1:])
    image = b"".join(int(w, 16).to_bytes(4, "little") for w in rom.read_text().split())
    setup = [divmod(int(w, 16), 1 << 32) for w in trace.read_text().split()]
    print(f"PASS: 11 PMP writes and checked readbacks before store at {check(image, setup):#x}")
