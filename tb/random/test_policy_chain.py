# SPDX-License-Identifier: Apache-2.0
"""Random policy updates against an F-RAM model at the pins, written from
docs/policy-store.md, docs/policy-nvm.md and docs/policy-fram.md.

Power cuts, resets, aborts and lost access can hit any clock. Bits in the memory
flip, writes are lost and lines carry errors. Whatever happens, an open policy
must equal the last one the memory holds, and a damaged one must stay closed.
"""
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

ONES = 2**32 - 1
TOKENS = {0xA5: 0, 0x5A: 1}         # selector byte to active bank
CUTS = ("power", "cold", "warm", "abort", "access")
LEGAL = {(0, 1), (1, 2), (1, 3), (2, 3)}
WRITES = ("bank", "selector")


def encode(tag, data):
    """Shortened extended Hamming code in inverted polarity."""
    payload, parity = ~(tag << 32 | data) & (1 << 35) - 1, 0
    places = [p for p in range(1, 42) if p & (p - 1)]
    for i, place in enumerate(places):
        if payload >> i & 1:
            parity ^= place
    even = (payload.bit_count() + parity.bit_count()) & 1
    return ~(even << 41 | parity << 35 | payload) & (1 << 42) - 1


def words(policy):
    """Three stored words of one policy record."""
    value = policy[0] << 32 | policy[1]
    record = (~value & (1 << 34) - 1) << 34 | value
    return [record >> 32 * i & ONES for i in range(3)]


def stored(index, data):
    """Six bytes as the memory holds them."""
    return (0x3F << 42 | encode(index, data)).to_bytes(6, "big")


class Fram:
    """FM25V02A pins, sampled once per clock after the rising edge."""

    def __init__(self):
        self.mem = bytearray(b"\xff" * 64)
        self.latch = False              # write enable
        self.cs, self.sck, self.miso = 1, 0, 0
        self.gap = 4
        self.deny = self.lose = self.noise = False
        self.written = None             # address of a byte stored on this clock
        self.bits, self.command, self.base, self.shift = 0, 0, 0, 0

    def power_off(self):
        self.latch, self.cs, self.sck, self.gap = False, 1, 0, 4

    def length(self):
        return 32 if self.base == 48 else 72

    def clock(self, cs, sck, mosi):
        self.written = None
        if self.cs and not cs:
            assert self.gap >= 4, "chip select raised too briefly"
            assert not sck, "clock not low at the start"
            self.bits = self.command = self.base = self.shift = 0
        if not cs and sck and not self.sck:
            self.shift = self.shift << 1 | mosi
            self.bits += 1
            if self.bits == 8:
                self.command = self.shift & 255
                assert self.command in (2, 3, 4, 5, 6), f"command {self.command:x}"
            if self.bits == 24 and self.command in (2, 3):
                self.base = self.shift & 0xFFFF
                assert self.base % 8 == 0 and self.base <= 48, f"address {self.base:x}"
            if self.command == 2 and self.bits > 24 and self.bits % 8 == 0:
                assert self.latch, "write without enable"
                if not self.lose:
                    self.written = self.base + self.bits // 8 - 4
                    self.mem[self.written] = self.shift & 255
        if not cs and self.sck and not sck:
            self.miso = 0
            if self.command == 5 and 8 <= self.bits < 16:
                self.miso = int(self.latch and self.bits == 14)
            if self.command == 3 and 24 <= self.bits < self.length():
                byte = self.mem[self.base + self.bits // 8 - 3]
                self.miso = byte >> 7 - self.bits % 8 & 1
            if self.noise and random.random() < 0.02:
                self.miso ^= 1
        if cs and not self.cs:
            want = {4: 8, 6: 8, 5: 16}.get(self.command) or self.length()
            assert self.bits == want, f"command {self.command} with {self.bits} bits"
            if self.command in (4, 6):
                self.latch = self.command == 6 and not self.deny
            if self.command == 2:
                self.latch = False
        self.gap = self.gap + 1 if cs else 0
        self.cs, self.sck = cs, sck


class Bench:
    def __init__(self, dut):
        self.dut, self.ram, self.cover = dut, Fram(), Counter()
        self.pins = {h._name: h for h in dut}
        self.levels = {}
        self.todo, self.plan = [], None
        self.pending = None
        self.updates = 0
        self.provision()

    def provision(self):
        """A trusted factory image with a random policy in a random bank."""
        # The adapter refuses a zero floor, so the factory never writes one.
        self.policy = (random.randrange(4) if random.random() < 0.3 else random.randrange(3),
                       random.choice((1, 1, random.randrange(1, 100), random.randrange(1, ONES), ONES - 1)))
        self.bank = random.randrange(2)
        self.ram.mem[:] = b"\xff" * 64
        self.write_record(self.bank, self.policy)
        if random.random() < 0.5:
            self.write_record(1 - self.bank, (random.randrange(4), random.randrange(1, ONES)))
        self.ram.mem[48] = (0xA5, 0x5A)[self.bank]
        self.damaged = False

    def write_record(self, bank, policy):
        for i, data in enumerate(words(policy)):
            index = 3 * bank + i
            self.ram.mem[8 * index:8 * index + 6] = stored(index, data)

    def watch(self):
        """Judge each stored byte: which bank, which value, in which order."""
        at = self.ram.written
        if at is None:
            return
        assert self.pending, f"write to {at:x} without an update"
        value = self.ram.mem[at]
        if at == 48:
            bank = 1 - self.bank
            assert value == (0xA5, 0x5A)[bank], f"selector byte {value:x}"
            got = [bytes(self.ram.mem[8 * i:8 * i + 6]) for i in range(3 * bank, 3 * bank + 3)]
            assert got == [stored(3 * bank + i, w) for i, w in enumerate(words(self.pending))], "published an unwritten record"
            self.policy, self.bank = self.pending, bank
            return
        index, byte = at // 8, at % 8
        assert index // 3 == 1 - self.bank, f"wrote the active bank at {at:x}"
        assert value == stored(index, words(self.pending)[index % 3])[byte], f"byte {at:x} is {value:x}"

    async def step(self, where=None, **drive):
        r = self.ram
        cut = None
        if self.plan and where and random.random() < self.plan[2] and \
                (self.plan[0] == where or self.plan[0] == self.writing()):
            cut, place, self.plan = self.plan[1], self.plan[0], None
            self.cover["cut", place, cut] += 1
        levels = {"por_n": cut != "power", "cold_n": cut not in ("power", "cold"), "rst_n": cut != "warm",
                  "abort": cut == "abort", "access": cut != "access", "advance": 0, "confirm": 0,
                  "miso": r.miso} | drive
        if not drive:
            levels |= {"target": random.randrange(4)}
        for name, value in levels.items():
            value = int(value)
            if self.levels.get(name) != value:
                self.levels[name] = value
                self.pins[name].value = value
        await RisingEdge(self.dut.clk)
        s = {n: int(self.pins[n].value) for n in ("ready", "done", "denied", "failed", "state", "floor")}
        if s["ready"]:
            assert cut in (None, "access"), "policy visible during a reset"
            assert (s["state"], s["floor"]) == self.policy, \
                f"policy {s['state'], s['floor']}, memory holds {self.policy}"
        else:
            assert (s["state"], s["floor"]) == (3, ONES), "closed policy shows a value"
        if cut == "power":
            # The supply fails: the transfer stops where it is.
            r.power_off()
            await FallingEdge(self.dut.clk)
        else:
            await FallingEdge(self.dut.clk)
            r.clock(*(int(self.pins[n].value) for n in ("cs_n", "sck", "mosi")))
            self.watch()
        s["cut"] = cut
        return s

    def writing(self):
        """What the memory is being asked to store right now."""
        r = self.ram
        if r.cs or r.command != 2 or r.bits < 24:
            return None
        return "selector" if r.base == 48 else "bank"

    async def hold(self, kind, clocks):
        """Keep a reset level for some clocks."""
        for _ in range(clocks):
            self.plan = ("hold", kind, 1)
            await self.step("hold")
        self.cover["cut", "hold", kind] -= clocks

    def damage(self):
        """Flip one to three bits of one stored word while the power is off."""
        kind = random.choice(("active", "active", "selector", "inactive"))
        if kind == "selector":
            bits = random.sample(range(8), random.choice((1, 2, 3)))
            base = 48
        else:
            bank = self.bank if kind == "active" else 1 - self.bank
            base = 8 * (3 * bank + random.randrange(3))
            bits = random.sample(range(48), random.choice((1, 2, 3)))
        for b in bits:
            self.ram.mem[base + b // 8] ^= 128 >> b % 8
        self.damaged = kind != "inactive"
        self.cover["damage", kind] += 1

    async def start(self, kind):
        """Restart after a cut and check the outcome of loading."""
        r = self.ram
        await self.hold(kind, random.choice((1, 1, 2, 20)))
        if kind in ("power", "cold"):
            r.deny = r.lose = r.noise = False
        if kind == "power":
            if random.random() < 0.1 or self.damaged or self.policy[0] == 3 or self.policy[1] > ONES - 99:
                self.provision()
            elif random.random() < 0.15:
                self.damage()
        if random.random() < 0.05:
            r.noise = True
        elif random.random() < 0.25:
            self.plan = ("load", random.choice(CUTS), 0.003)
        for clock in range(3000):
            s = await self.step("load")
            if s["cut"]:
                return s["cut"]
            if s["ready"]:
                assert not self.damaged, "opened a damaged policy"
                self.cover["load", "noisy" if r.noise else "good"] += 1
                self.pending, r.noise = None, False
                return None
            if s["failed"]:
                assert self.damaged or r.noise or kind != "power", "refused a good policy"
                self.cover["load", "refused damage" if self.damaged else "refused noise" if r.noise else "fault stays"] += 1
                # Only a fresh start may bring it back.
                for _ in range(random.choice((1, 50))):
                    assert (await self.step())["failed"] and not s["ready"], "fault cleared itself"
                return "power"
        assert False, "loading never finished"

    async def request(self):
        """One request on an open policy. Returns the reset to apply, if any."""
        r = self.ram
        state, floor = self.policy
        advance, confirm = random.choice(((1, 0), (0, 1), (0, 1), (0, 1), (1, 1)))
        target = random.randrange(4)
        version = random.choice((floor, floor - 1, 0, floor + 1, floor + random.randrange(1, 50), random.getrandbits(32)))
        version = min(max(version, 0), ONES)
        new, name = None, "both"
        if advance and not confirm:
            new, name = (target, floor) if (state, target) in LEGAL else None, "advance"
        elif confirm and not advance:
            new, name = (state, version) if version > floor else None, "confirm"
        fault = None
        if new:
            self.pending = new
            self.updates += 1
            if random.random() < 0.2:
                fault = random.choice(("deny", "lose", "noise"))
                setattr(r, fault, True)
            elif random.random() < 0.6:
                if not self.todo:
                    self.todo = random.sample([(w, c) for w in WRITES + ("update",) for c in CUTS], 15)
                place, kind = self.todo.pop()
                self.plan = (place, kind, {"bank": 0.005, "selector": 0.05, "update": 0.0005}[place])
        s = await self.step(advance=advance, confirm=confirm, target=target, version=version)
        assert s["ready"]
        if not new:
            s = await self.step()
            same = name == "confirm" and version == floor
            assert (s["done"], s["denied"], s["ready"]) == (same, not same, 1), f"{name} verdict"
            self.cover[name, "same version" if same else "denied"] += 1
            return None
        for clock in range(8000):
            noise = {"advance": random.getrandbits(1), "confirm": random.getrandbits(1)} if clock % 64 == 5 else {}
            s = await self.step("update", **noise)
            assert not s["denied"], "denied after acceptance"
            if s["cut"]:
                return s["cut"]
            if s["done"]:
                assert s["ready"] and self.policy == new, "reported an update that is not stored"
                assert fault in (None, "noise"), f"update finished despite {fault}"
                self.pending = None
                r.noise = False
                self.plan = None
                self.cover[name, "done"] += 1
                # A second write of the same bank would be a fault of its own.
                return None
            if s["failed"]:
                assert fault, f"update failed without a cause (noise {r.noise}, deny {r.deny}, lose {r.lose})"
                self.cover["update", "failed on " + fault] += 1
                return "power"
        assert False, "update never finished"


def goals():
    want = {("cut", w, c) for w in WRITES + ("update", "load") for c in CUTS}
    want |= {("damage", k) for k in ("active", "selector", "inactive")}
    want |= {("update", "failed on " + f) for f in ("deny", "lose", "noise")}
    want |= {("load", k) for k in ("good", "refused damage", "refused noise")}
    return want | {("advance", "done"), ("advance", "denied"), ("confirm", "done"), ("confirm", "denied"),
                   ("confirm", "same version"), ("both", "denied")}


@cocotb.test()
async def random_traffic(dut):
    """Run until the update budget is spent, then require every goal."""
    b = Bench(dut)
    dut.por_n.value = dut.cold_n.value = dut.version.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    await FallingEdge(dut.clk)
    cut, count = "power", int(os.environ.get("UPDATES", "150"))
    while b.updates < count:
        while cut:
            cut = await b.start(cut)
        cut = await b.request()
        if not cut and random.random() < 0.05:
            cut = random.choice(CUTS[:4])
    for key in sorted(b.cover, key=str):
        if b.cover[key]:
            dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    missing = sorted((k for k in goals() if b.cover[k] <= 0), key=str)
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
