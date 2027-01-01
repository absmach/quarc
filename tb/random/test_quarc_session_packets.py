# SPDX-License-Identifier: Apache-2.0
"""Random sessions and packets against a model written from docs/session.md,
docs/session-packets.md and docs/gcm.md.

Aborts, session closes, grant loss and both resets can cut any phase. The
model predicts keys, serials, handles, the receive floor, every output beat and
the number of cleanup clocks.
"""
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

from aesgcm import Gcm, blocks, check, hkdf

TOP = 2**64 - 1
CUTS = ("abort", "close", "grant", "warm", "cold")
PHASES = ("aad", "data", "verdict", "output")
SEEN = ("slot_clean", "gcm_clean", "open_ready", "active", "handles_exhausted", "open_error",
        "handle", "tx_iv", "issued", "exhausted", "ready", "done", "error", "in_ready",
        "out_valid", "out_tag", "out_last", "out_bytes", "out_data")


class Cut(Exception):
    """The current operation was cancelled."""


class Session:
    def __init__(self, shares, shared, transcript):
        ikm = (shares[0] ^ shares[1]).to_bytes(32, "little") + shared.to_bytes(32, "little")
        info = b"Quarc traffic v1" + transcript.to_bytes(32, "big")
        self.tx, self.rx = Gcm(hkdf(ikm, info + b"\x01")), Gcm(hkdf(ikm, info + b"\x02"))
        self.floor = 0


class Bench:
    def __init__(self, dut):
        self.dut = dut
        self.pins = {h._name: h for h in dut}
        self.outputs = [(n, self.pins[n]) for n in SEEN]
        self.levels, self.driven = {}, True
        self.cuts = []
        self.blocks = 1 << int(dut.BlockBits.value)
        self.cover = Counter()
        self.handles = self.serial = 0
        self.session = self.deriving = None
        self.busy = self.reading = False
        self.floor_next = None
        self.scrub, self.unsure = self.blocks, 0
        self.due = None
        self.plan = None
        self.material = None
        self.sent = []          # packets of this and earlier sessions

    def end(self, due=None):
        self.busy, self.scrub, self.due = False, self.blocks, due
        self.floor_next = None

    def close(self):
        self.session = self.deriving = None

    async def step(self, phase=None, allow=(), **drive):
        """One clock. Drive after the falling edge, compare before the rising edge."""
        d = self.dut
        cut = None
        if self.plan and phase == self.plan[0] and random.random() < self.plan[2]:
            cut, self.plan = self.plan[1], None
        # Inputs that must not matter now carry noise. The wide ones change
        # right after a request and then now and then, to save time.
        noise = {"open_session": 0, "start": 0, "in_valid": 0, "in_aad": random.getrandbits(1),
                 "in_last": random.getrandbits(1), "out_ready": random.getrandbits(1),
                 "decrypt": random.getrandbits(1)}
        if self.driven or random.random() < 0.1:
            noise |= {
                 "in_data": random.getrandbits(128),
                 "requested_handle": random.choice((self.handles, random.getrandbits(64))),
                 "rx_iv": random.getrandbits(96), "expected_tag": random.getrandbits(128),
                 "aad_bytes": random.getrandbits(16), "data_bytes": random.getrandbits(7),
                 "session0": random.getrandbits(256), "session1": random.getrandbits(256),
                 "shared": random.getrandbits(256), "transcript": random.getrandbits(256),
                 "authenticated": random.getrandbits(1), "kem_valid": random.getrandbits(1),
                 "x_valid": random.getrandbits(1)}
        self.driven = bool(drive)
        if self.busy:
            noise["start"] = random.getrandbits(1)
        if self.session or self.deriving:
            noise["open_session"] = random.getrandbits(1)
        levels = {"por_n": cut != "cold", "rst_n": cut != "warm", "grant": cut != "grant",
                  "close_session": cut == "close", "abort_op": cut == "abort"}
        inputs = noise | levels | drive
        for name, value in inputs.items():
            value = int(value)
            if self.levels.get(name) != value:
                self.levels[name] = value
                self.pins[name].value = value
        await RisingEdge(d.clk)
        s = {n: int(pin.value) for n, pin in self.outputs}

        live = cut in (None, "abort")
        if self.deriving and s["active"]:
            assert "active" in allow
            self.session, self.deriving = self.deriving, None
        active = bool(self.session) and live
        # Presenting verified data spends the serial, even if nobody takes it.
        if self.reading and active and (s["out_valid"] or s["done"]) and self.floor_next:
            self.session.floor, self.floor_next = self.floor_next, None
        for name in ("done", "error"):
            if name in allow and s[name]:
                self.end(name)

        want = {"active": active, "handle": self.handles if active else 0,
                "slot_clean": not (self.session or self.deriving),
                "open_ready": live and not (self.session or self.deriving) and self.handles != TOP,
                "handles_exhausted": self.handles == TOP, "exhausted": self.serial == TOP,
                "open_error": self.due == "open_error",
                "done": active and self.due == "done", "error": active and self.due == "error"}
        clean = not self.busy and not self.scrub
        if not self.unsure:
            want["gcm_clean"] = clean
            want["ready"] = clean and active and cut is None and (inputs["decrypt"] or self.serial != TOP)
        for name, value in want.items():
            assert s[name] == int(value), f"{name} is {s[name]}, expected {value} ({phase}, cut {cut})"
        if not (active and cut is None and self.busy):
            assert not s["out_valid"] and not s["in_ready"], "packet port open"
        if not s["out_valid"]:
            assert not (s["out_data"] or s["out_bytes"] or s["out_last"] or s["out_tag"]), "output leak"
        if "start" not in drive:
            assert not s["issued"] and not s["tx_iv"], "serial issued without a request"

        # State after this rising edge.
        self.due = None
        if self.scrub:
            self.scrub -= 1
        if self.unsure:
            self.unsure -= 1
        if cut:
            self.cover["cut", phase, cut] += 1
            if cut == "abort":
                if self.busy:
                    self.end("error")
                else:
                    cut = None      # nothing to cancel
            else:
                if self.busy:
                    # A verdict can fall on this clock and is hidden.
                    self.unsure = self.blocks + 2 if phase == "verdict" and live is False else 0
                    self.end()
                self.close()
                if cut in ("warm", "cold"):
                    self.scrub, self.unsure = self.blocks, 0
                if cut == "cold":
                    self.handles = self.serial = 0
        await FallingEdge(d.clk)
        if cut:
            raise Cut
        return s

    async def idle(self, clocks=1, phase="idle"):
        for _ in range(clocks):
            await self.step(phase)

    async def open(self):
        if self.session or self.handles == TOP:
            await self.idle(phase=None)
            return
        if not self.material or random.random() < 0.9:
            self.material = [random.getrandbits(256) for _ in range(4)]
        elif self.sent:
            self.cover["open", "same keys"] += 1
        s0, s1, shared, transcript = self.material
        ok = dict(authenticated=1, kem_valid=1, x_valid=1)
        bad = random.choice((None, None, None, *ok, "shared"))
        if bad == "shared":
            shared = 0
        elif bad:
            ok[bad] = 0
        await self.step(open_session=1, session0=s0, session1=s1, shared=shared, transcript=transcript, **ok)
        if bad:
            self.due = "open_error"
            self.cover["open denied", bad] += 1
            return
        self.handles += 1
        self.deriving = Session((s0, s1), shared, transcript)
        for _ in range(3000):
            await self.step("derive", allow=("active",))
            if self.session:
                self.cover["open", "done"] += 1
                return
        assert False, "key derivation never finished"

    async def packet(self):
        if not self.session:
            return await self.open()
        reading = random.random() < 0.6
        if not reading and self.serial == TOP:
            self.cover["tx", "exhausted"] += 1
            await self.idle(3)
            return
        while self.scrub or self.unsure:
            await self.idle()
        s = self.session
        aad = random.randbytes(random.choice((0, 1, 3, 15, 16, 17, 32, random.randrange(70))))
        room = 16 * self.blocks
        body = random.randbytes(random.choice((0, 0, 1, 15, 16, 17, room - 1, room, random.randrange(room))))
        size = len(body)
        why = random.choice((None,) * 8 + ("handle", "oversize") + (("iv", "iv", "iv") if reading else ()))
        handle = self.handles
        if why == "handle":
            handle = random.choice((handle - 1, handle + 1, 0, handle ^ 1 << random.randrange(64))) & TOP
        if why == "oversize":
            size = random.choice((room + 1, room + 16, 65535))

        serial, tag, forged = self.serial, bytes(16), None
        if reading:
            serial = s.floor + random.choice((0, 0, 0, 1, 2, random.randrange(1000)))
            if random.random() < 0.03:
                serial = TOP - 1
            if self.sent and random.random() < 0.15:
                # Anything recorded earlier, from this session or another.
                usable = [p for p in self.sent if p[4] == self.material and p[0] >= s.floor]
                serial, aad, body, tag, _ = random.choice(usable if usable and random.random() < 0.5 else self.sent)
                size = len(body) if why != "oversize" else size
                forged = "replay"
            if why == "iv":
                serial = random.choice((TOP, 1 << random.randrange(64, 96), max(s.floor - 1, 0), 0))
        iv = serial.to_bytes(12, "big")
        fresh = s.floor <= serial < TOP
        gcm = s.rx if reading else s.tx
        good = True
        if reading and fresh:
            if not forged:
                tag = gcm.tag(iv, aad, body)
                self.sent = self.sent[-20:] + [(serial, aad, body, tag, self.material)]
                forged = random.choice((None, None, None, "tag", "body", "aad", "direction"))
                flip = lambda v: bytes([*v[:-1], v[-1] ^ 1 << random.randrange(8)])
                if forged == "tag":
                    n = random.randrange(128)
                    tag = (int.from_bytes(tag, "big") ^ 1 << n).to_bytes(16, "big")
                elif forged == "body" and body:
                    body = flip(body)
                elif forged == "aad" and aad:
                    aad = flip(aad)
                elif forged == "direction":
                    tag = s.tx.tag(iv, aad, body)
            good = tag == gcm.tag(iv, aad, body)
        denied = handle != self.handles or (reading and not fresh)

        seen = await self.step(start=1, decrypt=reading, requested_handle=handle, rx_iv=serial if reading
                               else random.getrandbits(96), expected_tag=int.from_bytes(tag, "big"),
                               aad_bytes=len(aad), data_bytes=size)
        issued = not reading and not denied
        assert seen["issued"] == issued, "issued"
        assert seen["tx_iv"] == (self.serial if issued else 0), "transmit IV"
        name = "rx" if reading else "tx"
        self.serial += issued
        if denied or size > room:
            self.due = "error"
            self.cover[name, "denied", "oversize" if not denied else
                       "handle" if handle != self.handles else "iv"] += 1
            return
        self.busy, self.reading = True, reading
        self.floor_next = serial + 1 if reading else None
        beats = [(1, i == len(blocks(aad)) - 1, b, aad[16 * i:]) for i, b in enumerate(blocks(aad))]
        beats += [(0, i == len(blocks(body)) - 1, b, body[16 * i:]) for i, b in enumerate(blocks(body))]
        if random.random() < 0.35:
            # Work through every phase and kind in a random order.
            if not self.cuts:
                self.cuts = random.sample([(p, c) for p in PHASES for c in CUTS], len(PHASES) * len(CUTS))
            reach = {"aad": aad, "data": body, "verdict": True, "output": good and (body or not reading)}
            for pick in self.cuts:
                if reach[pick[0]]:
                    self.cuts.remove(pick)
                    self.plan = (*pick, 0.5 if pick[0] == "output" else random.choice((0.03, 0.2, 1)))
                    break
        broken = random.randrange(len(beats)) if beats and random.random() < 0.08 else None
        for i, (is_aad, last, data, rest) in enumerate(beats):
            value = int.from_bytes(data, "big")
            if len(rest) < 16:          # unused lanes are ignored
                value |= random.getrandbits(128 - 8 * len(rest))
            if i == broken:
                if random.getrandbits(1):
                    is_aad ^= 1
                else:
                    last ^= 1
            phase = "aad" if beats[i][0] else "data"
            while random.random() < 0.2:
                await self.step(phase)
            for _ in range(200):
                if (await self.step(phase, in_valid=1, in_aad=is_aad, in_last=last, in_data=value))["in_ready"]:
                    break
            else:
                assert False, "input stalled"
            if i == broken:
                self.end("error")
                self.cover[name, "malformed", phase] += 1
                return

        text = gcm.crypt(iv, body)
        out = [(0, reading and 16 * i + 16 >= len(text), min(16, len(text) - 16 * i), int.from_bytes(b, "big"))
               for i, b in enumerate(blocks(text))]
        if not reading:
            out.append((1, 1, 16, int.from_bytes(gcm.tag(iv, aad, text), "big")))
        waited, index = 0, 0
        allow = ("error",) if not good else ("done",) if not out else ()
        hurry = random.choice((0.2, 0.9))
        while True:
            taking = random.random() < hurry
            seen = await self.step("output" if index or waited < 0 else "verdict", allow=allow, out_ready=taking)
            if seen["error"] or seen["done"]:
                if seen["error"]:
                    self.cover["rx", "forged", forged] += 1
                else:
                    self.cover["rx", "empty"] += 1
                return
            if seen["out_valid"]:
                assert good and index < len(out), "released an unverified packet"
                got = tuple(seen[n] for n in ("out_tag", "out_last", "out_bytes", "out_data"))
                assert got == tuple(int(v) for v in out[index]), f"{name} beat {index}: {got}, expected {out[index]}"
                waited = -1
                index += taking
                if index == len(out):
                    self.end("done")
                    self.cover[name, "done"] += 1
                    if forged == "replay":
                        self.cover["rx", "recorded packet accepted"] += 1
                    return
            else:
                waited = waited + 1 if waited >= 0 else waited - 1
                assert -5 < waited < 200, "packet stalled"

    async def jump(self):
        """Restart cold and move the counters close to their end."""
        self.plan = ("idle", "cold", 1)
        try:
            await self.idle()
        except Cut:
            pass
        await self.idle(phase=None)
        which = random.choice((0, 1, 2))
        if which == 1:
            self.serial = TOP - random.randrange(1, 4)
            self.dut.packets.serial.value = self.serial
        elif which == 2:
            self.handles = TOP - random.randrange(1, 4)
            self.dut.slot.serial.value = self.handles
        await self.idle(phase=None)


def goals():
    want = {("cut", p, c) for p in PHASES + ("derive",) for c in CUTS}
    want |= {("open denied", r) for r in ("authenticated", "kem_valid", "x_valid", "shared")}
    want |= {("open", "done"), ("open", "same keys"), ("open", "exhausted"), ("tx", "exhausted")}
    want |= {(n, "denied", r) for n in ("tx", "rx") for r in ("handle", "oversize")} | {("rx", "denied", "iv")}
    want |= {(n, "malformed", p) for n in ("tx", "rx") for p in ("aad", "data")}
    want |= {("rx", "forged", f) for f in ("tag", "body", "aad", "direction", "replay")}
    return want | {("tx", "done"), ("rx", "done"), ("rx", "empty"), ("rx", "recorded packet accepted")}


@cocotb.test()
async def random_traffic(dut):
    """Run until the packet budget is spent, then require every goal."""
    assert check(os.environ["GCM_VECTORS"])
    b = Bench(dut)
    dut.por_n.value = dut.rst_n.value = dut.start.value = dut.open_session.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    for _ in range(3):
        await FallingEdge(dut.clk)
    for _ in range(int(os.environ.get("PACKETS", "1200"))):
        try:
            b.plan = None
            if not b.session and b.handles == TOP:
                b.cover["open", "exhausted"] += 1
                await b.idle(3)
            pick = random.random()
            if pick < 0.03 or b.handles == TOP and not b.session:
                await b.jump()
            elif pick < 0.10 or (b.session and b.session.floor > TOP - 2):
                b.plan = ("idle", random.choice(CUTS), 1)
                await b.idle()
            elif not b.session:
                if random.random() < 0.25:
                    b.plan = ("derive", random.choice(CUTS[1:] + ("abort",)), random.choice((0.002, 0.05)))
                await b.open()
            else:
                await b.packet()
            await b.idle(random.choice((0, 0, 1, 8)), phase=None)
        except Cut:
            pass
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(map(str, key)))
    missing = sorted(goals() - set(b.cover), key=str)
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
