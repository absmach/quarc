# SPDX-License-Identifier: Apache-2.0
"""Random host and service traffic against a mailbox model written from
docs/crypto-mailbox.md.

The host sends legal, illegal and altered APB transfers. The service stalls,
fails, answers early and sends too much. Abort, lost access and reset can cut
any phase. Every output is compared on every clock.
"""
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

COMMAND, STATUS, IRQ, CLEAR, UPLOAD, DOWNLOAD = 0, 4, 8, 12, 16, 20
OPS = {1: ("decapsulate", 272, 0), 2: ("generate", 0, 296), 5: ("encapsulate", 296, 272)}
CUTS = ("rst_ni", "access_i", "abort_i")
PHASES = ("wipe", "idle", "dispatch", "send", "receive", "report")
FAULTS = ("failed", "complete", "result", "overlap", "both")


class Model:
    def __init__(self):
        self.revoke()
        self.armed = None

    def revoke(self):
        self.phase, self.seen_low, self.pending = "wipe", False, False
        self.irq, self.command, self.ok = 0, 0, False
        self.uploads, self.results, self.sent, self.taken, self.expected = [], [], 0, 0, 0

    def legal_command(self, v):
        op, slot = v & 15, v >> 4
        return v < 128 and op in OPS and (slot == 0) == (op == 5) and len(self.uploads) == OPS[op][1]

    def readable(self):
        return self.phase == "report" and self.ok and self.taken < len(self.results)

    def legal(self, t):
        write, v = t["write"], t["data"]
        if t["prot"] != 1:
            return False
        return {COMMAND: write and self.phase == "idle" and self.legal_command(v),
                STATUS: not write,
                IRQ: not write or v < 2,
                CLEAR: write and self.phase in ("idle", "report") and v == 1,
                UPLOAD: write and self.phase == "idle" and len(self.uploads) < 296,
                DOWNLOAD: not write and self.readable()}.get(t["addr"], False)

    def status(self):
        report = self.phase == "report"
        left = len(self.results) - self.taken if self.readable() else 0
        return (left << 16 | len(self.uploads) << 4 | self.readable() << 3
                | (report and not self.ok) << 2 | report << 1 | (self.phase == "idle"))

    def clock(self, live, reset, t, s):
        """Return the outputs for these inputs, then move to the next state."""
        p = self.phase
        quiet = not (s["failed"] or s["complete"])
        send, receive = live and p == "send" and quiet, live and p == "receive" and quiet
        access = bool(t) and t["enable"]
        good = (access and live and self.armed is not None and self.legal(t) and t["strb"] == (15 if t["write"] else 0)
                and all(self.armed[k] == t[k] for k in ("addr", "write", "strb") + (("data",) if t["write"] else ())))
        taking = receive and len(self.results) < self.expected
        out = {"pready_o": not reset, "pslverr_o": access and not reset and not good,
               "irq_o": live and p == "report" and self.irq, "wipe_req_o": not live or p == "wipe",
               "cmd_valid_o": live and p == "dispatch", "cmd_o": self.command if live and p == "dispatch" else 0,
               "input_valid_o": send, "input_data_o": self.uploads[self.sent] if send else 0,
               "result_ready_o": taking, "prdata_o": 0}
        if good and not t["write"]:
            out["prdata_o"] = {STATUS: self.status(), IRQ: self.irq}.get(t["addr"]) \
                if t["addr"] != DOWNLOAD else self.results[self.taken]
        self.armed = dict(t) if t and not access and live and self.legal(t) else None
        if not live:
            self.revoke()
            return out, good
        if p == "wipe":
            if not self.seen_low:
                self.seen_low = not s["wipe_done"]
            elif s["wipe_done"]:
                self.phase = "report" if self.pending else "idle"
        elif p in ("dispatch", "send", "receive"):
            if not quiet or s["result"] and not taking:
                self.ok = bool(s["complete"] and not s["failed"] and not s["result"]
                               and p == "receive" and len(self.results) == self.expected)
                self.phase, self.seen_low, self.pending, self.uploads = "wipe", False, True, []
            elif p == "dispatch" and s["cmd_ready"]:
                self.phase = "send" if self.uploads else "receive"
            elif p == "send" and s["input_ready"]:
                self.sent += 1
                if self.sent == len(self.uploads):
                    self.phase = "receive"
            elif s["result"]:
                self.results.append(s["word"])
        if good and t["addr"] == DOWNLOAD:
            self.taken += 1
        elif good and t["write"]:
            if t["addr"] == IRQ:
                self.irq = t["data"]
            elif t["addr"] == UPLOAD:
                self.uploads.append(t["data"])
            elif t["addr"] == CLEAR:
                self.uploads, self.results, self.taken = [], [], 0
                self.phase, self.pending = "idle", False
            elif t["addr"] == COMMAND:
                self.phase, self.command, self.sent = "dispatch", t["data"], 0
                self.expected = OPS[t["data"] & 15][2]
        return out, good


class Bench:
    def __init__(self, dut):
        self.dut, self.m, self.cover = dut, Model(), Counter()
        self.pins = {h._name: h for h in dut}
        self.levels = {}
        self.fault = None
        self.faults, self.cuts, self.cut = [], [], None
        self.pace = 0.9
        self.jobs = 0

    # Host side: generators that yield one bus state per clock.
    def transfer(self, addr, write=0, data=None, twist=None):
        t = dict(addr=addr, write=write, data=random.getrandbits(32) if data is None else data,
                 strb=15 if write else 0, prot=1, enable=0)
        if twist == "strobe":
            t["strb"] ^= 1 << random.randrange(4)
        if twist == "protection":
            t["prot"] ^= 1 << random.randrange(3)
        if twist != "no setup":
            yield dict(t)
        t["enable"] = 1
        if twist == "altered":
            key = random.choice(("addr", "write", "strb", "data", "prot"))
            t[key] ^= 1 << random.randrange({"addr": 8, "write": 1, "strb": 4, "data": 32, "prot": 3}[key])
        yield dict(t)
        if twist == "repeated":
            yield dict(t)
        if twist:
            self.cover["twist", twist] += 1

    def stray(self):
        """A transfer unrelated to the job: mostly status reads, often illegal."""
        pick = random.random()
        if pick < 0.5:
            yield from self.transfer(random.choice((STATUS, STATUS, IRQ)))
        elif pick < 0.6:
            yield from self.transfer(IRQ, 1, random.getrandbits(1))
        elif pick < 0.8:
            addr = random.choice((COMMAND, STATUS, CLEAR, UPLOAD, DOWNLOAD, random.randrange(256)))
            write = random.getrandbits(1)
            # Keep the job's own data: no unplanned upload, read or clear.
            if (addr, write) not in ((UPLOAD, 1), (DOWNLOAD, 0)):
                data = random.choice((0, 2, 3, 1 << random.randrange(7, 32), random.getrandbits(7)))
                yield from self.transfer(addr, write, data)
        else:
            twist = random.choice(("strobe", "protection", "altered", "repeated", "no setup"))
            yield from self.transfer(STATUS, 0, twist=twist)

    def host(self):
        m = self.m
        while True:
            while m.phase != "idle":
                if m.phase == "report":
                    yield from self.transfer(CLEAR, 1, 1)
                yield from self.stray()
            op = random.choice(tuple(OPS))
            name, size, _ = OPS[op]
            goal = size if random.random() < 0.8 else random.choice((0, 1, 271, 273, 295, 296))
            busy, twist = random.choice((0.01, 0.01, 0.2)), random.random() < 0.3
            while len(m.uploads) < goal:
                if random.random() < busy:
                    yield from self.stray()
                    if m.phase != "idle":
                        break
                yield from self.transfer(UPLOAD, 1, twist=random.choice(("strobe", "altered", "repeated", "protection"))
                                         if twist and random.random() < 0.03 else None)
            if m.phase == "idle" and len(m.uploads) == 296:
                yield from self.transfer(UPLOAD, 1)
                self.cover["upload", "full"] += 1
            slot = 0 if op == 5 else random.randrange(1, 8)
            if random.random() < 0.3 and m.phase == "idle":
                wrong = random.choice((slot << 4 | random.choice((0, 3, 4, 6, 7, 9, 15)), (8 - slot & 7 if op == 5 else 0) << 4 | op,
                                       slot << 4 | op | 1 << random.randrange(7, 32)))
                if not m.legal_command(wrong):
                    yield from self.transfer(COMMAND, 1, wrong)
                    self.cover["submit", "refused"] += 1
            if goal != size:
                yield from self.transfer(COMMAND, 1, slot << 4 | op)
                if m.phase == "idle":
                    yield from self.transfer(CLEAR, 1, 1)
                    self.cover["upload", "discarded"] += 1
                continue
            yield from self.transfer(COMMAND, 1, slot << 4 | op)
            while m.phase not in ("report", "idle"):
                yield from self.stray() if random.random() < 0.3 else iter((None,))
            if m.phase != "report":
                continue
            self.jobs += 1
            self.cover["job", name, "ok" if m.ok else "failed"] += 1
            stop = random.choice((None, None, None, random.randrange(300)))
            while m.readable() and m.taken != stop:
                if random.random() < 0.05:
                    yield from self.stray()
                yield from self.transfer(DOWNLOAD)
            if m.readable():
                self.cover["output", "discarded"] += 1
            elif m.phase == "report":
                yield from self.transfer(DOWNLOAD)      # nothing left
            yield from self.transfer(CLEAR, 1, 1)

    # Service side: one set of replies per clock.
    def service(self):
        m, p = self.m, self.m.phase
        s = dict(cmd_ready=0, input_ready=0, result=0, word=random.getrandbits(32), complete=0, failed=0,
                 wipe_done=random.getrandbits(1))
        if p in ("wipe", "idle", "report"):
            self.fault = None
            if p != "wipe" and random.random() < 0.02:
                s[random.choice(("result", "complete", "failed", "cmd_ready", "input_ready"))] = 1
            return s
        if self.fault is None:
            self.pace = random.choice((0.3, 0.95))
            self.fault = ()
            if random.random() < 0.5:
                if not self.faults:
                    self.faults = [(p, f) for p in PHASES[2:5] for f in FAULTS] + [("receive", "excess")] * 2
                    random.shuffle(self.faults)
                # Take one this job can show. It stays listed until it happened.
                usable = [f for f in self.faults if f[0] != "send" or m.uploads]
                self.fault = (*random.choice(usable), random.choice((0.005, 0.1))) if usable else ()
        go = random.random() < self.pace
        full = len(m.results) == m.expected
        if self.fault and self.fault[0] == p and self.fault[1] != "excess" \
                and random.random() < (1 if p == "dispatch" else self.fault[2]):
            kind = self.fault[1]
            s["failed"], s["complete"] = kind in ("failed", "both"), kind in ("complete", "overlap", "both")
            s["result"] = kind in ("result", "overlap")
            if kind != "result" or p != "receive":      # a result is normal while receiving
                self.cover["fault", p, kind] += 1
            if self.fault[:2] in self.faults:
                self.faults.remove(self.fault[:2])
        elif p == "dispatch":
            s["cmd_ready"] = go
        elif p == "send":
            s["input_ready"] = go
        elif not full:
            s["result"] = go
        elif go:
            excess = self.fault[:2] == ("receive", "excess")
            s["result" if excess else "complete"] = 1
            if excess:
                self.cover["fault", "receive", "excess"] += 1
                if self.fault[:2] in self.faults:
                    self.faults.remove(self.fault[:2])
        return s

    async def step(self, t, cut=None):
        m = self.m
        s = self.service()
        levels = {"rst_ni": cut != "rst_ni", "access_i": cut != "access_i", "abort_i": cut == "abort_i"}
        bus = t or dict(addr=random.getrandbits(8), write=random.getrandbits(1), data=random.getrandbits(32),
                        strb=random.getrandbits(4), prot=random.getrandbits(3), enable=0)
        levels |= {"psel_i": bool(t), "penable_i": bus["enable"], "paddr_i": bus["addr"], "pwrite_i": bus["write"],
                   "pprot_i": bus["prot"], "pstrb_i": bus["strb"], "pwdata_i": bus["data"],
                   "cmd_ready_i": s["cmd_ready"], "input_ready_i": s["input_ready"], "result_valid_i": s["result"],
                   "result_data_i": s["word"], "complete_i": s["complete"], "failed_i": s["failed"],
                   "wipe_done_i": s["wipe_done"]}
        for name, value in levels.items():
            value = int(value)
            if self.levels.get(name) != value:
                self.levels[name] = value
                self.pins[name].value = value
        phase = m.phase
        want, good = m.clock(cut is None, cut == "rst_ni", t, s)
        await RisingEdge(self.dut.clk_i)
        for name, value in want.items():
            got = int(self.pins[name].value)
            assert got == int(value), f"{name} is {got:x}, expected {int(value):x} ({phase}, cut {cut}, bus {t})"
        if want["irq_o"]:
            self.cover["interrupt", "ok" if m.ok else "failed"] += 1
        if t and t["enable"]:
            self.cover["transfer", "accepted" if good else "refused"] += 1
        if cut:
            self.cover["cut", phase, cut] += 1
        await FallingEdge(self.dut.clk_i)

    async def run(self, jobs):
        host = self.host()
        while self.jobs < jobs:
            if self.cut is None and random.random() < 0.002:
                if not self.cuts:
                    self.cuts = random.sample([(p, c) for p in PHASES for c in CUTS], len(PHASES) * len(CUTS))
                self.cut = self.cuts.pop()
            bus = next(host)
            if self.cut and self.cut[0] == self.m.phase and random.random() < 0.1:
                for _ in range(random.choice((1, 1, 5))):
                    await self.step(bus, self.cut[1])
                self.cut, host = None, self.host()
            else:
                await self.step(bus)


def goals():
    want = {("cut", p, c) for p in PHASES for c in CUTS}
    want |= {("fault", p, f) for p in PHASES[2:5] for f in FAULTS} - {("fault", "receive", "result")}
    want |= {("job", n, r) for n, _, _ in OPS.values() for r in ("ok", "failed")}
    want |= {("twist", t) for t in ("strobe", "protection", "altered", "repeated", "no setup")}
    return want | {("fault", "receive", "excess"), ("upload", "full"), ("upload", "discarded"), ("submit", "refused"),
                   ("output", "discarded"), ("interrupt", "ok"), ("interrupt", "failed")}


@cocotb.test()
async def random_traffic(dut):
    """Run until enough jobs reported, then require every goal."""
    b = Bench(dut)
    dut.rst_ni.value = 0
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    await FallingEdge(dut.clk_i)
    await b.step(None, "rst_ni")
    await b.run(int(os.environ.get("JOBS", "120")))
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    missing = sorted(goals() - set(b.cover), key=str)
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
