# SPDX-License-Identifier: Apache-2.0
"""Random boot attempts against a model of the RoT decision written from
docs/rot.md.

Each attempt walks through start, verification, trial, health and commit. Wrong
evidence, lost trust, lost locks, storage faults and resets hit every phase.
The model predicts each permission on every clock and each failure code.
"""
import os
import random
from collections import Counter

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

ONES = 2**32 - 1
LOCKED = 2
RESETS = ("warm", "abort", "cold")
ORDER = ("idle", "verify", "trial", "healthy", "publish", "run")
# Failure codes of docs/rot.md.
FAULTS = {"error": {1}, "unavailable": {1}, "stray": {1}, "trust": {3}, "pmp": {4}, "ram": {4},
          "glitch": {1, 2}, "health": {7}, "commit": {8}}
WRONG = {"idle": ("attempt", "source", "image", "pmp", "ram", "verdict"),
         "verify": ("signature", "key", "attempt", "source", "image", "version", "zero", "local floor"),
         "trial": ("attempt", "health"),
         "healthy": ("attempt", "recovery", "recovery version")}
CODE = {"idle": {5}, "verify": {6}, "trial": {7}, "healthy": {8}}


def events():
    """Everything that must happen in every phase."""
    found = [(p, e) for p in ORDER for e in ("error", "unavailable", "stray", "trust", "glitch") + RESETS]
    found += [(p, e) for p in ORDER[1:] for e in ("pmp", "ram")]
    found += [(p, "health") for p in ORDER[:2]] + [(p, "commit") for p in ORDER[:3]]
    return found + [(p, "wrong " + w) for p, ws in WRONG.items() for w in ws]


def record(policy):
    value = policy[0] << 32 | policy[1]
    return (~value & (1 << 34) - 1) << 34 | value


class Bench:
    def __init__(self, dut):
        self.dut, self.cover = dut, Counter()
        self.pins = {h._name: h for h in dut}
        self.levels = {}
        self.minimum = int(dut.MinimumVersion.value)
        self.todo = []
        self.plan = None
        self.runs = 0
        self.last = 0
        self.phase, self.codes = "load", None
        self.local, self.retained, self.sure = self.minimum, 0, True
        self.wiped = self.armed = False
        self.valid, self.trust = 0, 1
        self.attempt = self.source = self.image = self.version = 0
        self.delay, self.staged, self.late = None, False, False
        self.provision()

    def provision(self):
        """Protected storage as the factory leaves it. Mostly usable."""
        self.bad = random.choice((None,) * 9 + ("lifecycle", "record", "selector", "floor"))
        floor = random.choice((self.minimum, self.minimum + random.randrange(100), random.randrange(self.minimum, ONES - 1000)))
        state = LOCKED
        if self.bad == "lifecycle":
            state = random.choice((0, 1, 3))
        if self.bad == "floor":
            floor = random.randrange(self.minimum)
        self.bank = random.randrange(2)
        self.policy = (state, floor)
        self.banks = [random.getrandbits(68), random.getrandbits(68)]
        self.banks[self.bank] = record(self.policy)
        if self.bad == "record":
            self.banks[self.bank] ^= 1 << random.randrange(68)
        self.selector = 1 if self.bank else 2
        if self.bad == "selector":
            self.selector = random.choice((0, 3))

    def settle(self):
        """A reset cut a storage write. It may still land, or tear a bank."""
        if self.delay is None:
            return
        kind, self.delay = self.asked, None
        if kind == "bank":
            new = record((LOCKED, self.version))
            mask = random.choice((0, ONES, random.getrandbits(68), (1 << 68) - 1))
            self.banks[1 - self.bank] = self.banks[1 - self.bank] & ~mask | new & mask
        elif random.getrandbits(1):
            self.publish()
            self.cover["reset", "after selection"] += 1

    def publish(self):
        self.bank, self.policy = 1 - self.bank, (LOCKED, self.version)
        self.selector = 1 if self.bank else 2

    async def step(self, then=None, codes=None, **drive):
        """One clock. The inputs lead to phase `then`, or to a halt with one of `codes`."""
        d, phase = self.dut, self.phase
        event = None
        if self.plan and self.plan[0] == phase and not drive and random.random() < self.plan[2]:
            event, self.plan = self.plan[1], None
            self.cover[phase, event] += 1
        ack = self.delay == 0
        pins = {"cold_ni": event != "cold", "rst_ni": event != "warm", "abort_i": event == "abort",
                "storage_valid_i": self.valid, "storage_error_i": event == "error", "program_ack_i": ack,
                "trust_valid_i": self.trust, "pmp_locked_i": event != "pmp", "ram_locked_i": event != "ram",
                "wipe_done_i": random.getrandbits(1), "start_i": 0, "verdict_valid_i": 0,
                "health_valid_i": event == "health", "commit_i": event == "commit",
                "bank0_i": self.banks[0], "bank1_i": self.banks[1], "selector_i": self.selector}
        if event == "unavailable":
            pins["storage_valid_i"] = 0
        if event == "stray":
            pins["program_ack_i"] = 1
        if event == "trust":
            pins["trust_valid_i"] = 0
        if event == "glitch":
            if random.getrandbits(1):
                pins[f"bank{self.bank}_i"] ^= 1 << random.randrange(68)
            else:
                pins["selector_i"] ^= random.choice((1, 2, 3))
        # Evidence that nobody asked for now: often true copies, so a missing
        # phase check would accept them.
        true = random.getrandbits(1)
        pins |= {"attempt_i": random.getrandbits(32), "source_i": random.getrandbits(2), "image_i": random.getrandbits(256),
                 "signature_ok_i": true, "key_allowed_i": true, "verdict_attempt_i": self.attempt,
                 "version_i": self.version or random.getrandbits(32), "verdict_source_i": self.source,
                 "verdict_image_i": self.image, "health_ok_i": true, "health_attempt_i": self.attempt,
                 "recovery_ok_i": true, "commit_attempt_i": self.attempt, "recovery_version_i": ONES}
        if phase in ("trial", "healthy", "run", "publish", "halt") and random.random() < 0.1:
            pins["verdict_valid_i"] = pins["start_i"] = 1       # too late, no effect
        if phase in ("healthy", "run", "publish", "halt") and random.random() < 0.1:
            pins["health_valid_i"] = 1
        if phase in ("run", "publish", "halt") and random.random() < 0.1:
            pins["commit_i"] = 1
        pins |= drive
        for name, value in pins.items():
            value = int(value)
            if self.levels.get(name) != value:
                self.levels[name] = value
                self.pins[name].value = value
        await RisingEdge(d.clk_i)
        s = {n: int(self.pins[n].value) for n in
             ("rom_enable_o", "app_enable_o", "start_ready_o", "verify_ready_o", "trial_o", "healthy_o", "confirmed_o",
              "debug_enable_o", "failure_o", "floor_o", "lifecycle_o", "wipe_req_o", "bank_we_o", "selector_we_o",
              "selector_data_o", "bank_data_o")}

        if event == "stray" and phase == "publish" and (s["bank_we_o"] or s["selector_we_o"]):
            self.cover[phase, event] -= 1       # it answers a live request
            event, ack = None, True
        reset = event in RESETS
        live = not reset
        sensed = live and pins["storage_valid_i"] and not pins["storage_error_i"]
        locks = pins["pmp_locked_i"] and pins["ram_locked_i"]
        if phase == "load" and live and s["rom_enable_o"]:
            assert self.usable(), f"opened an unusable policy ({self.bad})"
            phase = self.phase = "idle"
            self.retained = LOCKED
        if phase == "publish" and s["confirmed_o"]:
            assert self.policy == (LOCKED, self.version) and self.staged is not None, "confirmed without storage"
            phase = self.phase = "run"
            self.local = max(self.local, self.version)
        if phase == "load" and s["failure_o"]:
            want = {1} if event == "error" or self.bad in ("record", "selector", "floor") else {2}
            assert self.codes or not self.usable(), "refused a usable policy"
            assert s["failure_o"] in (self.codes or want), f"failure {s['failure_o']} ({self.bad})"
            self.cover["load refused", self.bad or "retained"] += 1
            phase, self.phase, self.codes = "halt", "halt", {s["failure_o"]}
            self.retained = max(self.retained, self.policy[0]) if self.bad in (None, "lifecycle") else self.retained

        ok = sensed and pins["trust_valid_i"] and event not in ("stray", "glitch")
        want = {"debug_enable_o": 0, "rom_enable_o": ok and phase in ("idle", "verify"),
                "start_ready_o": ok and locks and phase == "idle" and not pins["verdict_valid_i"],
                "verify_ready_o": ok and locks and phase == "verify", "trial_o": ok and locks and phase == "trial",
                "healthy_o": ok and locks and phase == "healthy", "confirmed_o": ok and locks and phase == "run"}
        want["app_enable_o"] = want["trial_o"] or want["healthy_o"] or want["confirmed_o"]
        if phase in ORDER and phase != "publish":
            want["floor_o"] = self.policy[1] if sensed and event != "glitch" else ONES
            want["lifecycle_o"] = LOCKED
        if phase in ORDER:
            want["failure_o"] = 0
            want["wipe_req_o"] = 0
        for name, value in want.items():
            assert s[name] == int(value), f"{name} is {s[name]}, expected {int(value)} ({phase}, event {event}, {drive})"
        if phase == "halt":
            # The store and the retained floor deny first and the code follows.
            if s["failure_o"] or not self.late:
                assert s["failure_o"] in self.codes, f"failure {s['failure_o']}, expected {self.codes}"
                self.codes = {s["failure_o"]}
                assert s["floor_o"] == ONES, "floor shown after a failure"
            self.late = False
        if phase not in ("publish",):
            assert not s["bank_we_o"] and not s["selector_we_o"], f"storage write in {phase}"
        self.wipe(s, pins, sensed)

        # Storage requests and replies.
        if phase == "publish" and event is None:
            request = "selector" if s["selector_we_o"] else "bank" if s["bank_we_o"] else None
            assert not ack or request, "request dropped before the reply"
            if request:
                assert self.version > self.old[1], "wrote an equal version"
                assert s["bank_data_o"] == record((LOCKED, self.version)), "wrong record"
                assert self.asked in (None, request), "request changed"
                if request == "bank":
                    assert s["bank_we_o"] == (1 if self.bank else 2) and not s["selector_we_o"], "wrote the active bank"
                else:
                    assert self.staged and not s["bank_we_o"], "published an unwritten bank"
                    assert s["selector_data_o"] == (2 if self.bank else 1), "selector value"
                if ack:
                    if request == "bank":
                        self.banks[1 - self.bank], self.staged = s["bank_data_o"], True
                    else:
                        self.publish()
                    self.asked = self.delay = None
                elif self.asked is None:
                    self.asked, self.delay = request, random.choice((0, 0, 1, 7))
                elif self.delay:
                    self.delay -= 1

        if event and phase == "publish" and self.policy == (LOCKED, self.version):
            # The commit may have finished unseen and raised the retained floor.
            self.sure = False
        if reset:
            self.settle()
            self.phase, self.codes, self.asked, self.staged = "load", None, None, False
            self.attempt = self.source = self.image = self.version = 0
            self.valid = 0
            if event == "cold":
                self.last, self.local, self.retained, self.sure = 0, self.minimum, 0, True
        elif event:
            self.settle()
            self.late = event == "glitch" and phase == "publish"
            self.codes = FAULTS[event] | ({1} if ack else set()) | ({9} if self.late else set())
            self.phase, self.asked = "halt", None
        elif codes:
            self.phase, self.codes = "halt", codes
        elif then:
            self.phase = then
        await FallingEdge(d.clk_i)
        s["event"] = event
        return s

    def wipe(self, s, pins, sensed):
        """RMA asks for an erase until the reply goes low, then high."""
        if self.retained == 3 and self.phase == "halt":
            assert s["wipe_req_o"] == (not self.wiped), "wipe request"
            self.cover["wipe", "done" if self.wiped else "asked"] += 1
        if not sensed:
            self.wiped = self.armed = False
        elif s["wipe_req_o"]:
            if not pins["wipe_done_i"]:
                self.armed = True
            elif self.armed:
                self.wiped = True

    def usable(self):
        return not self.bad and self.policy[0] == LOCKED and self.retained <= LOCKED

    async def reset(self, kind):
        for _ in range(random.choice((1, 1, 4))):
            self.plan = (self.phase, kind, 1)
            await self.step()
        if kind == "cold" and random.random() < 0.3 or self.bad:
            self.provision()
            self.cover["storage", "replaced"] += 1
        elif kind != "cold" and self.sure and random.random() < 0.1 and self.policy[1] > self.minimum:
            # Storage that forgot an update. The retained floor must still hold.
            self.policy = (LOCKED, self.minimum)
            self.banks[self.bank] = record(self.policy)

    async def load(self):
        for _ in range(random.randrange(4)):
            await self.step()           # storage is still sensing
        self.valid, self.trust = 1, random.random() < 0.8
        if self.trust == 0:
            for _ in range(random.choice((1, 10))):
                await self.step()
                if self.phase == "halt":
                    return
            self.cover["load", "waited for trust"] += 1
            self.trust = 1
        for _ in range(8):
            await self.step()
            if self.phase != "load":
                return
        assert False, "loading never finished"

    async def dwell(self):
        for _ in range(random.choice((0, 0, 1, 5))):
            if (await self.step())["event"]:
                return

    async def attempt_boot(self):
        """Walk as far as the plan allows. Any fault leaves the model halted."""
        planned = None
        if random.random() < 0.85:
            if not self.todo:
                self.todo = random.sample(events(), len(events()))
            usable = [e for e in self.todo if e[1] != "wrong local floor" or self.local > self.policy[1]]
            planned = usable[0] if usable else None
            if planned:
                self.todo.remove(planned)
                if not planned[1].startswith("wrong"):
                    self.plan = (*planned, 1 if planned[0] != "publish" else random.choice((0.1, 0.3, 1)))
        wrong = lambda p: planned[1][6:] if planned and planned[0] == p and planned[1].startswith("wrong") else None

        async def advance(drive, good):
            """Present the evidence. Afterwards the phase is right or halted."""
            phase = self.phase
            bad = wrong(phase)
            if bad:
                self.cover[planned] += 1
            await self.step(None if bad else good, CODE[phase] if bad else None, **drive)
            self.late |= bad == "local floor"

        async def arrive(phase):
            # A planned event needs a clock of its own in its phase.
            await self.dwell()
            while self.plan and self.plan[0] == phase and self.phase == phase:
                await self.step()
            return self.phase == phase

        if not await arrive("idle"):
            return
        bad = wrong("idle")
        attempt = self.last + random.choice((1, 1, 2, random.randrange(1, 1000), 2**31))
        if attempt > ONES:
            if self.last == ONES:
                return await self.reset("cold")
            attempt = ONES
        source, image = random.randrange(3), random.getrandbits(256) | 1 << random.randrange(256)
        if bad == "attempt":
            attempt = random.choice((self.last, 0, max(self.last - 1, 0)))
        drive = {"start_i": 1, "attempt_i": attempt, "source_i": 3 if bad == "source" else source,
                 "image_i": 0 if bad == "image" else image}
        if bad in ("pmp", "ram"):
            drive[bad + "_locked_i"] = 0
        if bad == "verdict":
            drive["verdict_valid_i"] = 1
        await advance(drive, "verify")
        if self.phase != "verify":
            return
        self.last = self.attempt = attempt
        self.source, self.image = source, image

        if not await arrive("verify"):
            return
        bad, floor = wrong("verify"), max(self.policy[1], self.local)
        version = min(floor + random.choice((0, 0, 1, random.randrange(1000))), ONES - 1)
        if bad == "version":
            version = random.choice((self.policy[1] - 1, random.randrange(self.policy[1])))
        if bad == "zero":
            version = 0
        if bad == "local floor":
            version = random.choice((self.policy[1], self.local - 1))
        flip = lambda v, n, when: v ^ 1 << random.randrange(n) if bad == when else v
        await advance({"verdict_valid_i": 1, "signature_ok_i": bad != "signature", "key_allowed_i": bad != "key",
                       "verdict_attempt_i": flip(attempt, 32, "attempt"), "verdict_source_i": flip(source, 2, "source"),
                       "verdict_image_i": flip(image, 256, "image"), "version_i": version}, "trial")
        if self.phase != "trial":
            return
        self.version, self.old = version, self.policy

        if not await arrive("trial"):
            return
        bad = wrong("trial")
        await advance({"health_valid_i": 1, "health_ok_i": bad != "health",
                       "health_attempt_i": flip(attempt, 32, "attempt")}, "healthy")
        if self.phase != "healthy" or not await arrive("healthy"):
            return
        bad = wrong("healthy")
        recovery = random.choice((version, version + 1, ONES))
        if bad == "recovery version":
            recovery = random.choice((version - 1, 0))
        self.asked, self.delay, self.staged = None, None, False
        await advance({"commit_i": 1, "recovery_ok_i": bad != "recovery", "commit_attempt_i": flip(attempt, 32, "attempt"),
                       "recovery_version_i": recovery}, "publish")
        for _ in range(100):
            if self.phase != "publish":
                break
            await self.step()
        assert self.phase != "publish", "publication never finished"
        if self.phase == "run":
            self.cover["run", "update" if version > self.old[1] else "same version"] += 1
            await arrive("run")
            await self.dwell()


def goals():
    want = set(events()) | {("load refused", r) for r in ("lifecycle", "record", "selector", "floor")}
    return want | {("run", "update"), ("run", "same version"), ("load", "waited for trust"),
                   ("wipe", "asked"), ("wipe", "done"), ("reset", "after selection")}


@cocotb.test()
async def random_traffic(dut):
    """Run until the attempt budget is spent, then require every goal."""
    b = Bench(dut)
    b.asked = b.old = None
    dut.cold_ni.value = 0
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    await FallingEdge(dut.clk_i)
    await b.reset("cold")
    for _ in range(int(os.environ.get("ATTEMPTS", "10000"))):
        b.plan = None
        if b.phase == "load":
            await b.load()
        if b.phase == "idle":
            await b.attempt_boot()
        if b.phase == "load":
            continue
        b.plan = None
        for _ in range(random.choice((1, 3, 10))):
            await b.step()              # a failure must stay until a reset
        await b.reset(random.choice(RESETS))
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    missing = sorted((g for g in goals() if b.cover[g] <= 0), key=str)
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
