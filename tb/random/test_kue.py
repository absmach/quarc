# SPDX-License-Identifier: Apache-2.0
"""Random key slot traffic against a model written from docs/key-slots.md.

Every operation can meet stalls, bus traffic, an abort, an early completion or
a reset on any clock. The model predicts each register, key word and erase.
"""
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

DECAP, KEYGEN, ERASE, ENCAPS = 1, 2, 4, 5
NAMES = {DECAP: "decap", KEYGEN: "keygen", ERASE: "erase", ENCAPS: "encaps"}
READY, DONE, DENIED, LIMIT, BUSY = 1, 2, 4, 8, 16
PULSES = ("bus_req", "bus_we", "engine_done", "engine_abort", "engine_clean",
          "pair_valid", "key_ready")


class Reset(Exception):
    """A random reset cut the current operation short."""


class Slot:
    def __init__(self, flags, limit, pairs):
        self.flags, self.limit, self.pairs, self.count = flags, limit, pairs, 0


class Bench:
    def __init__(self, dut):
        self.dut = dut
        self.pairs = int(dut.Pairs.value)
        self.first = int(dut.OmitSlotZero.value)
        self.cover = Counter()
        self.commits = self.expected_commits = 0
        self.reset_in, self.reset_share, self.reset_chance = None, 0.15, 0
        self.power_on()

    def power_on(self):
        self.slots = [None] * 8
        self.selected = self.first
        self.status = 0
        self.enables = 0
        self.busy = True

    # One clock. Inputs change after the falling edge, outputs are read just
    # before the rising edge, registered replies after it.
    async def step(self, phase=None, **drive):
        d = self.dut
        if phase and phase == self.reset_in and random.random() < self.reset_chance:
            self.cover["reset", phase] += 1
            await self.reset()
            raise Reset
        for name in PULSES:
            getattr(d, name).value = drive.get(name, 0)
        reply = None
        if phase and random.random() < 0.3:
            reply = self.interfere()
        for name, value in drive.items():
            getattr(d, name).value = value
        if "in0" not in drive:
            d.in0.value, d.in1.value = random.getrandbits(32), random.getrandbits(32)
        await RisingEdge(d.clk)
        seen = {n: int(getattr(d, n).value) for n in
                ("pair_ready", "key_valid", "out0", "out1", "commit", "wipe_req",
                 "idle", "slot_valid", "irq_done", "irq_error")}
        assert seen["key_valid"] or seen["out0"] == seen["out1"] == 0, "key visible while invalid"
        assert seen["idle"] == (not self.busy), "idle"
        assert seen["slot_valid"] == any(self.slots), "slot_valid"
        assert seen["irq_done"] == bool(self.enables & 1 and self.status & DONE), "irq_done"
        assert seen["irq_error"] == bool(self.enables & 2 and self.status & (DENIED | LIMIT)), "irq_error"
        if phase in NAMES.values():
            assert not seen["wipe_req"], "wipe during an operation"
        self.commits += seen["commit"]
        await FallingEdge(d.clk)
        if reply is not None:
            assert int(d.bus_ack.value) == 1, "missing acknowledgement"
            assert int(d.bus_rdata.value) == reply, f"busy read {int(d.bus_rdata.value):x}, expected {reply:x}"
        return seen

    def interfere(self):
        """Bus traffic that must not disturb a running operation."""
        d = self.dut
        write = random.random() < 0.6
        addr = random.choice((0, 0, 4, 8, 0x14, 0x18, 0x1c))
        d.bus_req.value, d.bus_we.value, d.bus_addr.value = 1, write, addr
        d.bus_be.value = 15
        d.bus_wdata.value = random.randrange(128) if addr == 0 else random.getrandbits(32)
        return 0 if write else self.peek(addr)

    def peek(self, addr):
        slot = self.slots[self.selected]
        if addr == 4:
            return BUSY if self.busy else READY | self.status
        if slot and addr == 0x14:
            return slot.limit << 16 | slot.flags
        if slot and addr == 0x18:
            return slot.count
        return 0

    async def read(self, addr):
        expected = self.peek(addr)
        await self.step(bus_req=1, bus_addr=addr)
        got = int(self.dut.bus_rdata.value)
        assert got == expected, f"register {addr:x} is {got:x}, expected {expected:x}"

    async def reset(self):
        d = self.dut
        self.reset_in = None
        for name in PULSES:
            getattr(d, name).value = random.getrandbits(1)
        d.rst_n.value = 0
        await Timer(1, "ns")
        for name in ("key_valid", "out0", "out1", "pair_ready", "commit"):
            assert int(getattr(d, name).value) == 0, f"{name} during reset"
        assert int(d.wipe_req.value) == 1, "no wipe during reset"
        for _ in range(random.randint(1, 3)):
            await FallingEdge(d.clk)
        d.rst_n.value = 1
        self.power_on()
        for _ in range((8 - self.first) * self.pairs):
            await self.step("boot", engine_clean=random.getrandbits(1))
        for _ in range(random.randint(0, 4)):
            assert (await self.step("boot"))["wipe_req"], "wipe dropped early"
        await self.step("boot", engine_clean=1)
        self.busy = False
        self.check_memory()
        await self.read(4)
        if random.random() < 0.7:       # otherwise interrupts must stay off
            self.enables = random.randrange(4)
            await self.step(bus_req=1, bus_we=1, bus_addr=0x1c, bus_be=15, bus_wdata=self.enables)

    def check_memory(self):
        for n in range(self.first, 8):
            slot = self.slots[n]
            for i in range(self.pairs):
                at = (n - self.first) * self.pairs + i
                got = tuple(int(bank.mem[at].value) for bank in (self.dut.bank0, self.dut.bank1))
                assert got == (slot.pairs[i] if slot else (0, 0)), f"slot {n} word {i} is {got}"

    def judge(self, op, target, word, be, t):
        """The reply this command must get: run, denied or limit."""
        slot = self.slots[target]
        if be != 15 or word >> 7:
            return "denied"
        engine = t["engine_ready"] and not t["engine_abort"] and not t["engine_done"]
        private = target >= self.first
        granted = target == t["grant_slot"]
        if op == KEYGEN and private and t["provision_ok"] and granted and engine and \
                t["policy"] & 7 == 6 and not (slot and slot.flags & 8):
            return "run"
        if op == DECAP and private and slot and engine:
            return "limit" if slot.limit and slot.count >= slot.limit else "run"
        if op == ENCAPS and target == 0 and engine:
            return "run"
        if op == ERASE and private and t["erase_ok"] and granted:
            return "run"
        return "denied"

    async def command(self):
        r = random.random
        op = random.choice((DECAP,) * 5 + (KEYGEN,) * 4 + (ERASE, ENCAPS, random.randrange(16)))
        live = [n for n in range(8) if self.slots[n]]
        target = random.choice(live) if op == DECAP and live and r() < 0.9 else random.randrange(8)
        if op == ENCAPS and r() < 0.8:
            target = 0
        word = op | target << 4 | (1 << random.randrange(7, 32) if r() < 0.03 else 0)
        be = random.randrange(15) if r() < 0.03 else 15
        t = dict(provision_ok=int(r() < 0.9), erase_ok=int(r() < 0.8),
                 grant_slot=target if r() < 0.9 else random.randrange(8),
                 policy=random.choice((6, 6, 14)) if r() < 0.9 else random.randrange(16),
                 use_limit=random.choice((0, 1, 2, 3, 0xffff)), engine_ready=int(r() < 0.95),
                 engine_abort=int(r() < 0.03), engine_done=int(r() < 0.03))
        slot = self.slots[target]
        if slot and op == DECAP and r() < 0.05:
            # Reach the saturation point without 65,535 operations.
            slot.count = random.choice((0xfffe, 0xffff))
            self.dut.count[target].value = slot.count
        verdict = self.judge(op, target, word, be, t)
        await self.step(bus_req=1, bus_we=1, bus_addr=0, bus_be=be, bus_wdata=word, **t)
        started = int(self.dut.engine_start.value)
        name = NAMES.get(op, "unknown")
        self.cover[name, verdict] += 1
        assert started == (verdict == "run" and op != ERASE), f"{name} {verdict} started {started}"
        if be == 15 and word >> 7 == 0:
            self.selected = target
        self.status = {"denied": DENIED, "limit": LIMIT, "run": 0}[verdict]
        # Grants belong to the command edge only.
        for field in ("provision_ok", "erase_ok"):
            getattr(self.dut, field).value = random.getrandbits(1)
        self.dut.policy.value, self.dut.grant_slot.value = random.randrange(16), random.randrange(8)
        self.dut.use_limit.value = random.getrandbits(16)
        if verdict == "run":
            self.busy = True
            if r() < self.reset_share:
                self.reset_in = name + random.choice(("", " clean", " scrub"))
                self.reset_chance = random.choice((0.02, 0.2, 0.7))
            if started:
                assert int(self.dut.engine_keygen.value) == (op == KEYGEN), "operation select"
                assert int(self.dut.engine_encaps.value) == (op == ENCAPS), "operation select"
            await getattr(self, "run_" + name)(target, t)
        self.reset_in = None
        for addr in (4, 0x14, 0x18):
            await self.read(addr)
        assert self.commits == self.expected_commits, "commit count"
        if r() < 0.2:
            self.check_memory()

    async def fail(self, name, where):
        """Cancel the operation during this clock."""
        how = random.choice(("abort", "early", "both")) if where != "finish" else \
            random.choice(("abort", "both"))
        seen = await self.step(name, engine_abort=int(how != "early"), engine_done=int(how != "abort"),
                               pair_valid=1, key_ready=1)
        assert not (seen["pair_ready"] or seen["key_valid"]), "transfer during abort"
        self.cover[name, where, how] += 1

    async def finish(self, name, failed):
        """Completion, cleanup and the scrub after a failed generation."""
        if not failed:
            for _ in range(random.choice((0, 0, 1, 5))):
                await self.step(name)
            if random.random() < 0.1:
                await self.fail(name, "finish")
                failed = True
            else:
                await self.step(name, engine_done=1)
        for _ in range(random.choice((0, 0, 1, 6))):
            late = random.random() < 0.05
            seen = await self.step(name + " clean", engine_abort=int(late))
            assert seen["wipe_req"], "no wipe request"
            if late:
                self.cover[name, "late abort"] += 1
                failed = True
        late = random.random() < 0.05
        if late:
            self.cover[name, "abort with clean"] += 1
        failed |= late
        self.expected_commits += not failed
        await self.step(name + " clean", engine_clean=1, engine_abort=int(late))
        if failed and name == "keygen":
            await self.scrub("keygen scrub")
        self.status = DENIED if failed else DONE
        self.busy = False
        self.cover[name, "failed" if failed else "done"] += 1
        return not failed

    async def scrub(self, phase):
        for _ in range(self.pairs):
            seen = await self.step(phase, engine_abort=int(random.random() < 0.1),
                                   engine_done=int(random.random() < 0.1), pair_valid=1)
            assert not seen["pair_ready"] and not seen["commit"], "transfer during scrub"

    async def run_keygen(self, target, t):
        self.slots[target] = None
        stop = random.randrange(self.pairs) if random.random() < 0.2 else None
        pairs = []
        while len(pairs) < self.pairs:
            if len(pairs) == stop:
                await self.fail("keygen", "load")
                break
            pair = random.getrandbits(32), random.getrandbits(32)
            valid = int(random.random() < 0.8)
            seen = await self.step("keygen", pair_valid=valid, in0=pair[0], in1=pair[1])
            assert seen["pair_ready"], "load stalled"
            if valid:
                pairs.append(pair)
        if await self.finish("keygen", len(pairs) < self.pairs):
            self.slots[target] = Slot(t["policy"], t["use_limit"], pairs)

    async def run_decap(self, target, t):
        slot = self.slots[target]
        if slot.count == 0xffff:
            self.cover["decap", "saturated"] += 1
        slot.count = min(slot.count + 1, 0xffff)
        stop = random.randrange(self.pairs) if random.random() < 0.2 else None
        ready, n, failed = 0, 0, False
        while n < self.pairs:
            if n == stop and random.random() < 0.5:
                await self.fail("decap", "send")
                failed = True
                break
            ready = int(random.random() < 0.7)
            seen = await self.step("decap", key_ready=ready)
            if seen["key_valid"]:
                assert (seen["out0"], seen["out1"]) == slot.pairs[n], f"key word {n}"
                n += ready
        await self.finish("decap", failed)

    async def run_encaps(self, target, t):
        await self.finish("encaps", False)

    async def run_erase(self, target, t):
        self.slots[target] = None
        await self.scrub("erase")
        self.status, self.busy = DONE, False
        self.cover["erase", "done"] += 1


def goals():
    want = {(n, v) for n in NAMES.values() for v in ("run", "denied", "done")}
    want |= {("decap", "limit"), ("decap", "saturated"), ("unknown", "denied")}
    want |= {(n, v) for n in ("keygen", "decap", "encaps")
             for v in ("failed", "late abort", "abort with clean")}
    want |= {(n, w, h) for n, w in (("keygen", "load"), ("decap", "send")) for h in ("abort", "early", "both")}
    want |= {(n, "finish", h) for n in ("keygen", "decap", "encaps") for h in ("abort", "both")}
    want |= {("reset", p) for p in ("keygen", "keygen clean", "keygen scrub", "decap", "decap clean",
                                    "encaps", "encaps clean", "erase")}
    return want


@cocotb.test()
async def random_traffic(dut):
    """Run until the operation budget is spent, then require every goal."""
    b = Bench(dut)
    for name in PULSES + ("provision_ok", "erase_ok", "grant_slot", "policy", "use_limit",
                          "in0", "in1", "bus_addr", "bus_wdata", "bus_be"):
        getattr(dut, name).value = 0
    dut.engine_ready.value = 1
    dut.rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    await FallingEdge(dut.clk)
    await b.reset()
    count = int(os.environ.get("OPERATIONS", "4000"))
    for _ in range(count):
        try:
            await b.command()
        except Reset:
            b.commits = b.expected_commits = 0
    # A short run with full-size keys checks the data path, not the goals.
    missing = sorted(goals() - set(b.cover), key=str) if count >= 1000 else []
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
