# SPDX-License-Identifier: Apache-2.0
"""Random traffic through the seed collector and HMAC_DRBG against a model
written from docs/crypto-random.md and SP 800-90A section 10.1.2.

Raw words arrive with gaps, the consumer stalls, and health alarms and resets
hit every phase. Every output word is compared.
"""
import hashlib
import hmac
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

PHASES = ("seed", "nonce", "reseed", "working", "offered")
CUTS = ("alarm", "reset")


class Drbg:
    """HMAC_DRBG with SHA-256, without personalization or additional input."""

    def __init__(self, seed):
        self.key, self.value = bytes(32), b"\x01" * 32
        self.update(seed)

    def mac(self, data):
        return hmac.digest(self.key, data, hashlib.sha256)

    def update(self, data=b""):
        for separator in (b"\0", b"\1") if data else (b"\0",):
            self.key = self.mac(self.value + separator + data)
            self.value = self.mac(self.value)
        self.requests = 0 if data else self.requests + 1

    def request(self):
        out = b""
        for _ in range(4):
            self.value = self.mac(self.value)
            out += self.value
        self.update()
        return [int.from_bytes(out[i:i + 4], "big") for i in range(0, 128, 4)]


class Bench:
    def __init__(self, dut):
        self.dut, self.cover = dut, Counter()
        self.interval = int(dut.ReseedInterval.value)
        self.fault = False
        self.todo, self.plan = [], None
        self.restart()

    def restart(self):
        self.drbg, self.raw, self.entropy, self.words = None, b"", b"", []
        self.quiet, self.held = 0, False

    def collecting(self):
        return not self.words and (not self.drbg or self.drbg.requests == self.interval)

    def phase(self):
        if self.collecting():
            return "reseed" if self.drbg else "nonce" if self.entropy else "seed"
        return "offered" if self.held else "working"

    def absorb(self, word):
        self.raw += word.to_bytes(4, "big")
        if len(self.raw) < 128:
            return
        digest, self.raw = hashlib.sha256(self.raw).digest(), b""
        if self.drbg:
            self.drbg.update(digest)
            self.cover["reseed", "done"] += 1
        elif not self.entropy:
            self.entropy = digest
            return
        else:
            self.drbg = Drbg(self.entropy + digest[:16])
        self.words = self.drbg.request()

    async def step(self, raw, ready, cut=None):
        d, phase = self.dut, self.phase()
        if self.plan and self.plan[0] == phase and random.random() < self.plan[2]:
            cut, self.plan = self.plan[1], None
            self.cover[phase, cut] += 1
        word = random.choice((0, 2**32 - 1, random.getrandbits(32), random.getrandbits(32)))
        d.rst_n.value, d.raw_fail.value = cut != "reset", cut == "alarm"
        d.raw_valid.value, d.raw_word.value, d.ready.value = raw, word, ready
        await RisingEdge(d.clk)
        fail, valid, taken, out = (int(s.value) for s in (d.fail, d.valid, d.raw_ready, d.word_out))
        assert fail == (self.fault or cut == "alarm"), "alarm"
        if cut or self.fault:
            assert not valid and not taken, "active during an alarm or reset"
        assert valid or not out, "word visible while invalid"
        if self.held and not cut:
            assert valid, "offered word withdrawn"
        if taken:
            assert self.collecting(), "collected raw words without need"
        if valid:
            assert self.words, "word without fresh seed"
            assert out == self.words[0], f"word {out:08x}, expected {self.words[0]:08x}"
        self.quiet = 0 if valid or taken or cut or self.fault else self.quiet + 1
        # Six HMAC steps of at most five blocks, a hundred clocks each.
        assert self.quiet < 5000, "generator stalled"
        self.held = bool(valid and not ready)
        if cut:
            self.restart()
            self.fault = cut == "alarm"
        elif taken and raw:
            self.absorb(word)
        elif valid and ready:
            self.words.pop(0)
            self.cover["word", "ok"] += 1
            if not self.words and self.drbg.requests < self.interval:
                self.words = self.drbg.request()
        await FallingEdge(d.clk)
        return cut


@cocotb.test()
async def random_traffic(dut):
    """Run until the clock budget is spent, then require every goal."""
    b = Bench(dut)
    dut.rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    await FallingEdge(dut.clk)
    await b.step(0, 0, "reset")
    events = [(p, c) for p in PHASES for c in CUTS]
    source = sink = 0.5
    for clock in range(int(os.environ.get("CLOCKS", "200000"))):
        if clock % 512 == 0:
            source, sink = random.choice((0.02, 0.5, 1)), random.choice((0.02, 0.5, 1))
        if not b.plan and random.random() < 0.001:
            b.todo = b.todo or random.sample(events, len(events))
            b.plan = (*b.todo.pop(), random.choice((0.002, 0.02)))
        if b.plan and b.plan[0] in ("seed", "nonce") and b.drbg:
            await b.step(0, 0, "reset")         # only a restart leads back there
        if b.fault:
            # Only a reset clears an alarm, whatever else happens.
            for _ in range(random.choice((1, 20))):
                await b.step(1, 1)
            await b.step(0, 0, "reset")
        await b.step(random.random() < source, random.random() < sink)
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    missing = [g for g in events + [("reseed", "done")] if b.cover[g] <= 0]
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
