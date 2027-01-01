# SPDX-License-Identifier: Apache-2.0
"""Random data and fetch traffic over the SoC bus.

Several programs run at once. Each owns one device and checks every reply
against its own model. A random arbiter interleaves their accesses back to
back, as a pipelined Ibex does, and random resets cut everything short.
"""
import hashlib
import os
import random
from collections import Counter, deque

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

SHA, TRNG, KEYS, LIFECYCLE, BOOT, NTT = (0x10000000 + x for x in (0, 0x500, 0x400, 0x600, 0x700, 0x800))
UART, TIMER = 0x20000100, 0x20000200
ROM_WORDS, RAM_BASE, RAM_WORDS = 8192, 0x14000, 8192
CONFIRM = 0x51415243
Q = 3329


def ntt(f):
    """FIPS 203 Algorithm 9."""
    f, i, length = list(f), 1, 128
    while length >= 2:
        for start in range(0, 256, 2 * length):
            zeta = pow(17, int(f"{i:07b}"[::-1], 2), Q)
            i += 1
            for j in range(start, start + length):
                t = zeta * f[j + length] % Q
                f[j + length], f[j] = (f[j] - t) % Q, (f[j] + t) % Q
        length //= 2
    return f


def basemul(f, g):
    """FIPS 203 Algorithms 11 and 12."""
    h = []
    for i in range(128):
        gamma = pow(17, 2 * int(f"{i:07b}"[::-1], 2) + 1, Q)
        a0, a1, b0, b1 = f[2*i], f[2*i+1], g[2*i], g[2*i+1]
        h += [(a0 * b0 + a1 * b1 * gamma) % Q, (a0 * b1 + a1 * b0) % Q]
    return h


def rd(addr):
    return 0, addr, 0, 15


def wr(addr, data, be=15):
    return 1, addr, data, be


class Bench:
    def __init__(self, dut, rom):
        self.dut, self.rom = dut, rom
        self.cover = Counter()
        self.ram = [0] * RAM_WORDS      # the simulated RAM starts at zero
        self.clock = 0
        self.confirmed = self.matched = 0

    # Programs. Each yields accesses and receives (data, error).
    def prog_ram(self, low, high):
        while True:
            n = random.choice((low, high - 1, random.randrange(low, high), random.randrange(low, high)))
            if random.random() < 0.5:
                data, be = random.getrandbits(32), random.choice((15, 15, random.randrange(16)))
                got = yield wr(RAM_BASE + 4 * n, data, be)
                assert got == (0, 0), f"RAM write reply {got}"
                self.cover["ram", "partial" if be != 15 else "word"] += 1
            else:
                got = yield rd(RAM_BASE + 4 * n)
                assert got == (self.ram[n], 0), f"RAM word {n} is {got}, expected {self.ram[n]:x}"
                self.cover["ram", "read"] += 1

    def prog_rom(self):
        while True:
            n = random.choice((0, ROM_WORDS - 1, random.randrange(ROM_WORDS)))
            got = yield rd(4 * n)
            assert got == (self.rom[n], 0), f"ROM word {n} is {got}"
            self.cover["rom"] += 1

    def prog_sha(self):
        modes = ((hashlib.sha3_256, 136, 32), (hashlib.sha3_512, 72, 64),
                 (hashlib.shake_128, 168, None), (hashlib.shake_256, 136, None))
        assert (yield rd(SHA + 4)) == (1, 0), "SHA-3 status after reset"
        yield wr(SHA + 0x14, 4)
        assert (yield rd(SHA + 4)) == (9, 0), "LEN accepted without a seed"
        for _ in range(5):
            assert (yield wr(SHA + 0x2c, random.getrandbits(32))) == (0, 0)
        while True:
            m = random.randrange(4)
            make, rate, fixed = modes[m]
            size = random.choice((0, 1, 3, 4, rate - 1, rate, rate + 1, random.randrange(3 * rate)))
            message = random.randbytes(size)
            assert (yield wr(SHA + 8, m)) == (0, 0)
            assert (yield wr(SHA + 0x14, size)) == (0, 0)
            stop = random.randrange(size // 4 + 1) if random.random() < 0.15 else None
            for i in range(0, size, 4):
                if i // 4 == stop:
                    break
                word = int.from_bytes(message[i:i+4], "little")
                if random.random() < 0.3:
                    share = random.getrandbits(32)
                    yield wr(SHA + 0x20, share)
                    word ^= share
                # Bytes past the end must be ignored.
                if size - i < 4:
                    word ^= random.getrandbits(32) & ~((1 << 8 * (size - i)) - 1)
                assert (yield wr(SHA + 0xc, word)) == (0, 0)
            if stop is not None and stop < (size + 3) // 4:
                self.cover["sha", "abandoned"] += 1
                continue
            words = fixed // 4 if fixed else random.choice((1, 8, rate // 4, rate // 4 + 3))
            digest = make(message).digest() if fixed else make(message).digest(4 * words)
            for i in range(words):
                if random.random() < 0.3:
                    a, b = (yield rd(SHA + 0x24)), (yield rd(SHA + 0x28))
                    got = a[0] ^ b[0], a[1] | b[1]
                else:
                    got = yield rd(SHA + 0x10)
                want = int.from_bytes(digest[4*i:4*i+4], "little")
                assert got == (want, 0), f"SHA-3 mode {m} size {size} word {i} is {got[0]:x}, expected {want:x}"
            self.cover["sha", m] += 1

    def prog_ntt(self):
        ops = []
        while True:
            ops = ops or random.sample((1, 2, 3), 3)
            a, b = ([random.randrange(Q) for _ in range(256)] for _ in range(2))
            op = ops.pop()
            # The inverse gets the transform of a known polynomial.
            load = ntt(a) if op == 2 else a + b if op == 3 else a
            want = {1: ntt(a), 2: a, 3: basemul(a, b)}[op]
            yield wr(NTT, 0)
            for c in load:
                assert (yield wr(NTT + 8, c)) == (0, 0)
            yield wr(NTT, 0x10 | op)
            # Coefficient accesses right after the start meet a busy engine.
            began, late = self.clock, False
            for _ in range(random.choice((0, 1, 3))):
                access = random.choice((rd(NTT + 8), wr(NTT + 8, random.randrange(Q))))
                got = yield access
                # Other programs can delay the access past the end.
                late |= self.clock - began > 200
                assert late or got == (0, 0), "busy NTT returned a coefficient"
            while (yield rd(NTT + 4))[0] & 1:
                pass
            assert (yield rd(NTT + 4)) == (2, 0), "NTT status"
            if late:
                continue
            if random.random() < 0.5:
                yield wr(NTT, 0)        # the start already rewound both pointers
            for i, c in enumerate(want):
                got = yield rd(NTT + 8)
                assert got == (c, 0), f"NTT op {op} coefficient {i} is {got}, expected {c}"
            self.cover["ntt", op] += 1

    def prog_uart(self):
        """The transmit pin is wired to the receive pin."""
        while True:
            byte = random.randrange(256)
            while (yield rd(UART + 4))[0] & 1:
                pass
            yield wr(UART, byte)
            while not (yield rd(UART + 4))[0] & 2:
                pass
            got = yield rd(UART + 8)
            assert got == (byte, 0), f"UART byte is {got}, expected {byte}"
            self.cover["uart"] += 1

    def prog_timer(self):
        """Time must advance by exactly one each clock, also across the carry."""
        base = None
        while True:
            if base is None or random.random() < 0.1:
                start = random.choice((0, 0xffffff00, 0xfffffffe, random.getrandbits(32)))
                high = random.choice((0, 1, 0xffffffff, random.getrandbits(32)))
                yield wr(TIMER, 0)      # no carry between the two writes
                yield wr(TIMER + 4, high)
                yield wr(TIMER, start)
                # Calibrate once: a later high word shows whether a carry was lost.
                got = (yield rd(TIMER))[0]
                base = (got - self.clock) % 2**32
                carried = got < start
                got = yield rd(TIMER + 4)
                now = (base + self.clock) % 2**32
                carried |= now < start
                assert got == ((high + carried) % 2**32, 0), f"timer high word {got}"
                self.cover["timer", "carry" if carried else "set"] += 1
            got = yield rd(TIMER)
            assert got == ((base + self.clock) % 2**32, 0), "timer drift"
            self.cover["timer", "read"] += 1

    def prog_status(self):
        """Boot and lifecycle registers, and devices that need a confirmed boot."""
        while True:
            pick = random.randrange(8)
            if pick == 0:
                assert (yield rd(BOOT)) == (3, 0), "version floor"
            elif pick == 1:
                assert (yield rd(BOOT + 4)) == (5, 0), "image version"
            elif pick == 2:
                assert (yield rd(BOOT + 8))[1] == 0
            elif pick == 3:
                # A wrong word, lane or second confirmation is an error.
                word = CONFIRM ^ (1 << random.randrange(32)) if random.random() < 0.7 else CONFIRM
                be = random.randrange(15) if random.random() < 0.3 else 15
                before = self.confirmed
                got = yield wr(BOOT + 8, word, be)
                good = word == CONFIRM and be == 15 and not before
                assert got == (0, int(not good)), f"boot confirmation reply {got}"
                assert self.confirmed == (before or good), "boot confirmation state"
                self.cover["confirm", "accepted" if good else "refused"] += 1
            elif pick == 4:
                # The platform provides the boot state, so bits 1:0 stay Manufacturing.
                got = yield rd(LIFECYCLE)
                assert got == (0, 0), f"lifecycle {got}"
                assert (yield wr(LIFECYCLE, random.getrandbits(32)))[1] == 1, "lifecycle write"
                assert (yield rd(LIFECYCLE + 4 * random.randrange(1, 64)))[1] == 1, "lifecycle hole"
            else:
                base = random.choice((TRNG, KEYS))
                got = yield rd(base + 4)
                assert got[1] in (0, 1)     # exact permission: see reply_error
                self.cover["gated", got[1]] += 1

    def prog_illegal(self):
        """Near misses around every mapped region."""
        while True:
            pick = random.randrange(5)
            addr = random.choice((0x8000, 0x13ffc, 0x1c000, 0x10000, 0x20000, 0x10000300, 0x10000900, 0x10000f00,
                                  0x10001000, 0x0ffffffc, 0x20000000, 0x20000300, 0x20001000, 0xfffffffc))
            if pick == 0:
                addr = random.choice((0, RAM_BASE, SHA, NTT, UART, TIMER, BOOT, LIFECYCLE)) ^ \
                    1 << random.randrange(18, 32)
                if addr < 0x8000 or addr >> 12 in (0x10000, 0x20000):
                    continue
            write = random.random() < 0.5
            if pick == 1:
                write, addr = True, 4 * random.randrange(ROM_WORDS)
            got = yield (write, addr, random.getrandbits(32), 15)
            assert got == (0, 1), f"illegal access {addr:x} returned {got}"
            self.cover["illegal"] += 1

    def programs(self):
        half = RAM_WORDS // 2
        return [self.prog_ram(0, half), self.prog_ram(half, RAM_WORDS), self.prog_rom(), self.prog_sha(),
                self.prog_ntt(), self.prog_uart(), self.prog_timer(), self.prog_status(), self.prog_illegal()]

    def store(self, write, addr, data, be):
        """RAM keeps its contents across a reset, so follow each granted write."""
        n = (addr - RAM_BASE) // 4
        if write and 0 <= n < RAM_WORDS:
            mask = sum(0xff << 8 * i for i in range(4) if be >> i & 1)
            self.ram[n] = self.ram[n] & ~mask | data & mask

    async def reset(self):
        d = self.dut
        d.rst_n.value = d.data_req.value = d.instr_req.value = 0
        d.boot_confirmed.value = self.confirmed = self.matched = 0
        d.policy_state.value, d.policy_ready.value = 0, 1
        for _ in range(random.randint(1, 4)):
            await RisingEdge(d.clk)
            self.clock += 1
            await FallingEdge(d.clk)
            assert not int(d.data_rvalid.value) and not int(d.data_err.value), "reply during reset"
        d.rst_n.value = 1

    async def session(self, clocks):
        """Run all programs from reset for a number of clocks."""
        d = self.dut
        await self.reset()
        programs = self.programs()
        ready = {p: next(p) for p in programs}      # next access of each idle program
        pending, waiting = deque(), None            # granted accesses, access on the bus
        fetch, load, policy = None, random.choice((0.3, 0.9, 1)), 1
        weight = [random.choice((1, 1, 4, 20)) for _ in programs]
        weight[4] = 40      # an NTT run needs over a thousand accesses
        confirmed = 0
        for _ in range(clocks):
            # Keep a request stable until its grant, as Ibex does.
            if waiting is None and ready and random.random() < load:
                p = random.choices(list(ready), [weight[programs.index(p)] for p in ready])[0]
                waiting = p, ready.pop(p)
            if waiting:
                d.data_we.value, d.data_addr.value, d.data_wdata.value, d.data_be.value = waiting[1]
            d.data_req.value = int(waiting is not None)
            pc = random.choice((4 * random.randrange(ROM_WORDS), random.getrandbits(32) & ~3))
            fetching = random.random() < 0.5
            d.instr_req.value, d.instr_addr.value = int(fetching), pc
            # The platform can withdraw the policy or disagree about the state.
            if random.random() < (0.005 if policy else 0.05):
                policy = random.getrandbits(1)
                d.policy_ready.value = policy
                self.matched = random.choice((0, 0, 0, 1, 2, 3))
                d.policy_state.value = self.matched
            d.boot_confirmed.value = confirmed
            d.uart_rx.value = int(d.uart_tx.value)
            await RisingEdge(d.clk)
            self.clock += 1
            granted, confirm = int(d.data_gnt.value), int(d.boot_confirm.value)
            slow = bool(pending) and pending[-1][2]
            assert granted == (waiting is not None and policy and not slow), "grant"
            if waiting and waiting[1][:3] == (1, BOOT + 8, CONFIRM) and waiting[1][3] == 15 and granted:
                assert confirm == (not confirmed), "confirmation pulse"
            else:
                assert not confirm, "stray confirmation"
            open_devices = policy and self.matched == 0 and confirmed
            await FallingEdge(d.clk)
            confirmed = self.confirmed = confirmed | confirm
            # Replies come one clock after the grant. SHA-3 may take longer.
            valid = int(d.data_rvalid.value)
            if granted:
                p, access = waiting
                page = access[1] >> 8
                self.store(*access)
                gated = page in (TRNG >> 8, KEYS >> 8)
                pending.append([p, access, page == SHA >> 8, gated and not open_devices, gated])
                waiting = None
            expect = bool(pending) and (not pending[0][2] or (slow and valid))
            assert valid == expect, f"reply {valid}, expected {expect} for {pending}"
            if valid:
                p, access, _, closed, gated = pending.popleft()
                reply = int(d.data_rdata.value), int(d.data_err.value)
                if gated:
                    assert reply[1] == closed, f"gated device answered {reply}"
                    assert not closed or reply[0] == 0, "data from a closed device"
                ready[p] = p.send(reply)
            else:
                assert int(d.data_err.value) == 0 and int(d.data_rdata.value) == 0, "data without a reply"
            if fetching:
                hit = pc < 4 * ROM_WORDS
                got = tuple(int(x.value) for x in (d.instr_rvalid, d.instr_err, d.instr_rdata))
                assert got == ((1, 0, self.rom[pc // 4]) if hit else (1, 1, 0x13)), f"fetch {pc:x} returned {got}"
                self.cover["fetch", hit] += 1
            else:
                assert not int(d.instr_rvalid.value), "stray fetch reply"
        self.cover["reset while", "busy" if pending else "idle"] += 1


GOALS = {("ram", "partial"), ("ram", "word"), ("ram", "read"), ("rom",), ("sha", "abandoned"), ("uart",),
         ("timer", "carry"), ("timer", "set"), ("timer", "read"), ("confirm", "accepted"), ("confirm", "refused"),
         ("gated", 0), ("gated", 1), ("illegal",), ("fetch", True), ("fetch", False),
         ("reset while", "busy"), ("reset while", "idle")} | \
    {("sha", m) for m in range(4)} | {("ntt", op) for op in (1, 2, 3)}


@cocotb.test()
async def random_traffic(dut):
    rom = [int(line, 16) for line in open(os.environ["ROM"])]
    for name in ("rst_n", "data_req", "data_we", "data_be", "data_addr", "data_wdata", "instr_req", "instr_addr",
                 "policy_done", "lc_transition", "lc_authorized", "lc_root_valid", "lc_target", "spi_sck",
                 "spi_mosi", "boot_confirmed", "policy_state"):
        getattr(dut, name).value = 0
    dut.policy_ready.value = dut.uart_rx.value = dut.spi_cs_n.value = 1
    dut.version_floor.value, dut.image_version.value = 3, 5
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    await FallingEdge(dut.clk)
    b = Bench(dut, rom)
    left = int(os.environ.get("CLOCKS", "120000"))
    clocks = left // 2      # one long session, then short ones
    while left > 0:
        await b.session(clocks)
        left -= clocks
        clocks = random.choice((50, 300, 3000, 15000))
    for key in sorted(b.cover, key=str):
        dut._log.info("%7d  %s", b.cover[key], key)
    missing = sorted(GOALS - {k if isinstance(k, tuple) else (k,) for k in b.cover}, key=str)
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
