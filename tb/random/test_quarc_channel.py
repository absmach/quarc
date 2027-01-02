# SPDX-License-Identifier: Apache-2.0
"""Random channel negotiations against a peer written from docs/channel.md.

The test plays the peer, the ML-KEM service, the signer and the noise source.
Wrong evidence, lost permissions, resets and silence hit every phase. X25519
and the ML-DSA verifier are stand-ins that the test answers with real values,
see channel_stubs.sv.
"""
import os
import random
from collections import Counter
from hashlib import sha256, shake_256

import cocotb
from cocotb.clock import Clock
from cocotb.utils import get_sim_steps, get_sim_time
from cocotb.triggers import ClockCycles, FallingEdge, First, RisingEdge

from aesgcm import blocks
from test_quarc_random import Drbg
from test_quarc_session_packets import Session
from x25519 import check, x25519

PHASES = ("collect", "result", "public", "proof", "verdict", "agree", "sign", "message", "signature", "finish",
          "confirm", "confirming", "connected", "packet")
CUTS = ("close", "grant", "warm", "cold", "key", "fault", "alarm", "wipe")
SILENT = ("collect", "result", "proof", "sign", "message", "signature", "finish", "confirm")
WRONG = ("signer pin", "device pin", "kem fault", "signature", "signer", "zero share", "short response", "long response", "tag")
PROOF = 1952 + 3309
# Outputs that may be active, by phase.
PORTS = {"pk_valid": ("collect",), "ct_ready": ("collect",), "kem_pk_ready": ("collect",), "kem_ct_valid": ("collect",),
         "challenge_valid": ("public", "proof", "verdict"), "proof_ready": ("public", "proof"), "sign_i": ("sign",),
         "message_valid": ("message",), "response_valid": ("signature",), "signature_ready": ("signature",),
         "finish_valid": ("finish",), "confirm_ready": ("confirm",), "ready": ("connected", "packet"),
         "issued": ("connected",), "in_ready": ("packet",), "out_valid": ("packet",), "done": ("connected", "packet"),
         "error": ("connected", "packet")}
DATA = {"pk_word": "pk_valid", "kem_ct_word": "kem_ct_valid", "challenge_id": "challenge_valid", "public_key": "challenge_valid",
        "message_byte": "message_valid", "message_last": "message_valid", "response_last": "response_valid", "response_byte": "response_valid", "finish_iv": "finish_valid",
        "finish_tag": "finish_valid", "handle": "connected", "tx_iv": "issued", "out_data": "out_valid"}


# The bits of channel_flags in channel_stubs.sv, lowest first.
FLAGS = ("connected", "failed", "available", "raw_ready", "sign_cancel", "kem_enable", *PORTS)[::-1]


class Cut(Exception):
    """The exchange or session is over."""


def big(data):
    return int.from_bytes(data, "big")


class Bench:
    def __init__(self, dut):
        self.dut, self.cover = dut, Counter()
        self.pins = {h._name: h for h in dut}
        self.levels = {}
        self.exchange, self.verifier = dut.handshake.agreement, dut.handshake.verifier
        self.flags = dut.status.flags
        self.clock, self.started = get_sim_steps(10, "ns"), 0
        self.limit = 2 ** int(dut.TimeoutBits.value) - 1
        self.packet_limit = 2 ** int(dut.PacketTimeoutBits.value) - 1
        self.phase, self.plan, self.todo, self.wrongs, self.silent = "idle", None, [], [], []
        self.age, self.alarmed, self.noise = None, False, {}
        self.serial = self.handles = self.last_id = self.attempts = 0
        self.exact = True
        self.seed()
        self.stream = []

    def seed(self):
        """The generator restarts: new raw words, new stream."""
        self.raw, self.entropy, self.drbg, self.stream, self.used = b"", b"", None, [], 0

    def words(self, upto):
        while len(self.stream) < upto:
            self.stream += self.drbg.request()
        return self.stream

    def absorb(self, word):
        self.raw += word.to_bytes(4, "big")
        if len(self.raw) == 128:
            digest, self.raw = sha256(self.raw).digest(), b""
            if self.entropy:
                self.drbg = Drbg(self.entropy + digest[:16])
            else:
                self.entropy = digest

    def drive(self, values):
        for name, value in values.items():
            value = int(value)
            if self.levels.get(name) != value:
                self.levels[name] = value
                self.pins[name].value = value

    async def step(self, **drive):
        """One clock in the current phase. Raises Cut when a planned event ends it."""
        phase, event = self.phase, None
        if self.plan and self.plan[0] == phase and random.random() < self.plan[2]:
            event, self.plan = self.plan[1], None
            # Planned events stay listed until they happened.
            self.todo = [e for e in self.todo if e != (phase, event)]
            if event == "silence" and phase in self.silent:
                self.silent.remove(phase)
            if event == "silence":
                await self.silence()
            self.cover["cut", phase, event] += 1
        raw = random.getrandbits(32)
        pins = {"por_n": event != "cold", "rst_n": event != "warm", "grant": event not in ("grant", "wipe"),
                "close_session": event == "close", "wipe_i": event == "wipe", "raw_fail": event == "alarm",
                "key_valid": event != "key", "fault": event == "fault", "begin_exchange": 0,
                "raw_valid": random.random() < 0.9, "raw_word": raw,
                "kem_pk_valid": 0, "kem_ct_ready": 0, "kem_result": 0, "kem_fault": 0, "sign_ready": 0, "message_ready": 0,
                "signature_valid": 0, "signature_last": 0, "pk_ready": random.getrandbits(1), "ct_valid": 0,
                "proof_valid": 0, "response_ready": random.getrandbits(1), "finish_ready": 0, "confirm_valid": 0,
                "start": 0, "abort_op": 0, "in_valid": 0, "out_ready": 0}
        if phase not in ("connected", "packet"):
            # Application traffic during negotiation must have no effect.
            if random.random() < 0.1:
                self.noise = {"start": random.getrandbits(1), "in_valid": random.getrandbits(1),
                              "abort_op": random.getrandbits(1), "requested_handle": self.handles,
                              "decrypt": random.getrandbits(1)}
            pins |= self.noise
        self.drive(pins | drive)
        await RisingEdge(self.dut.clk)
        flags = int(self.flags.value)
        s = {n: flags >> i & 1 for i, n in enumerate(FLAGS)}
        every = random.random() < 0.05
        for name, owner in DATA.items():
            if not (every or s[owner]):
                continue            # mostly look at data only while it is valid
            s[name] = int(self.pins[name].value)
            assert s[owner] or not s[name], f"{name} shows a value without {owner}"
        for name, phases in PORTS.items():
            assert not s[name] or (phase in phases and not event), f"{name} active in {phase} (event {event})"
        assert s["connected"] == (phase in ("connected", "packet") and not event), f"connected in {phase}"
        assert s["sign_cancel"] == (event is not None and phase in ("message", "signature")), "signer cancel"
        late = self.age is not None and self.age >= self.limit
        assert s["failed"] == (event in ("fault", "alarm") or self.alarmed or phase == "failed" or late), f"failed {s['failed']} in {phase} ({event})"
        if event or phase in ("idle", "failed"):
            assert not s["kem_enable"], "KEM enabled"
        if s["raw_ready"] and pins["raw_valid"]:
            self.absorb(raw)
        if self.age is not None:
            self.age += 1
        if event in ("warm", "cold", "wipe", "alarm"):
            self.seed()
        if event == "cold":
            self.serial = self.handles = self.last_id = self.attempts = 0
            self.exact = True
        await FallingEdge(self.dut.clk)
        if event == "alarm":
            # Only a reset clears the alarm.
            self.age, self.phase = None, "idle"
            self.drive({"raw_fail": 0, "key_valid": 1})
            for _ in range(random.choice((1, 9))):
                await RisingEdge(self.dut.clk)
                assert int(self.dut.failed.value) and not int(self.dut.available.value), "alarm forgotten"
                await FallingEdge(self.dut.clk)
            self.plan, self.alarmed = ("idle", "warm", 1), True
            try:
                await self.step()
            finally:
                self.alarmed = False
        if event:
            raise Cut
        return s

    async def silence(self):
        """Nobody answers. The deadline must end the exchange on its exact clock."""
        self.cover["silence", self.phase] += 1
        quiet = ("kem_pk_valid", "kem_ct_ready", "ct_valid", "kem_result", "proof_valid", "sign_ready", "message_ready",
                 "signature_valid", "finish_ready", "confirm_valid", "start", "in_valid", "raw_valid")
        self.drive(dict.fromkeys(quiet, 0))
        left = self.limit - self.age
        assert left > 2
        early = await First(ClockCycles(self.dut.clk, left), rise := RisingEdge(self.dut.failed))
        assert early is not rise, "deadline too early"
        await RisingEdge(self.dut.clk)
        assert int(self.dut.failed.value) and not int(self.dut.kem_enable.value), "deadline missed"
        await FallingEdge(self.dut.clk)
        await self.failure()

    async def failure(self):
        """The failed state lasts one clock, then the channel is idle."""
        self.phase, self.age, self.plan = "failed", None, None
        await self.step()
        self.phase = "idle"
        raise Cut

    async def flow(self, source, sink):
        """One clock of a stream with random gaps: (valid, ready)."""
        return random.random() < source, random.random() < sink

    async def compute(self, public):
        """Answer one X25519 operation. Returns the scalar it used."""
        for _ in range(4000):
            if int(self.exchange.busy.value):
                break
            await self.step(**self.hold)
        else:
            assert False, "X25519 never started"
        assert int(self.exchange.op.value) == public, "X25519 operation"
        scalar, point = int(self.exchange.k.value), int(self.exchange.u.value)
        assert point == self.peer, "peer coordinate"
        for _ in range(random.choice((0, 3, 40))):
            await self.step()
        value = x25519(scalar, 9 if public else point)
        self.exchange.answer.value = value
        (self.exchange.good if value else self.exchange.bad).value = 1
        if not value:
            self.zero = True
        try:
            await self.step()
        finally:
            self.exchange.good.value = self.exchange.bad.value = 0
        return scalar, value

    async def negotiate(self, wrong):
        b = random.randbytes
        pin, device = b(32), b(32)
        signer_key, peer_scalar = b(1952), random.getrandbits(256)
        pin = shake_256(signer_key).digest(32)
        self.peer = 0 if wrong == "zero share" else x25519(peer_scalar, 9)
        sent = {"signer pin": (bytes(32), device), "device pin": (pin, bytes(32))}.get(wrong, (pin, device))
        self.hold = {}
        # Wait for every block to finish its cleanup.
        for _ in range(900):
            s = await self.step()
            if s["available"]:
                break
        else:
            assert False, "channel never became available"
        await self.step(begin_exchange=1, pinned_signer=big(sent[0]), device_id=big(sent[1]), peer=self.peer)
        if wrong in ("signer pin", "device pin"):
            await self.failure()
        self.attempts += 1
        self.phase, self.age = "collect", 0

        # Public key out, ciphertext in, both through the hash.
        public, cipher = b(1184), b(1088)
        fast = random.choice((0.7, 0.95, 1))
        for name, data, size in (("pk", public, 296), ("ct", cipher, 272)):
            i = offered = 0
            while i < size:
                word = int.from_bytes(data[4 * i:4 * i + 4], "little")
                offered = offered or random.random() < fast
                taking = random.random() < fast
                fault = wrong == "kem fault" and random.random() < 0.003
                if name == "pk":
                    s = await self.step(kem_pk_valid=offered, kem_pk_word=word, pk_ready=taking, kem_fault=fault)
                    assert not s["ct_ready"] and not s["kem_ct_valid"], "ciphertext before the key"
                    assert not s["pk_valid"] or offered and s["pk_word"] == word, "public key word"
                    assert not s["kem_pk_ready"] or taking
                    moved = s["pk_valid"] and taking
                    assert moved == (s["kem_pk_ready"] and offered), "word moved on one side only"
                else:
                    s = await self.step(ct_valid=offered, ct_word=word, kem_ct_ready=taking, kem_fault=fault)
                    assert not s["pk_valid"] and not s["kem_pk_ready"], "public key word after its end"
                    assert not s["kem_ct_valid"] or offered and s["kem_ct_word"] == word, "ciphertext word"
                    moved = s["kem_ct_valid"] and taking
                    assert moved == (s["ct_ready"] and offered), "word moved on one side only"
                if fault:
                    await self.failure()
                if moved:
                    i, offered = i + 1, 0
        self.phase = "result"
        shares = [random.getrandbits(256) for _ in range(2)]
        for _ in range(random.choice((0, 5, 200))):
            await self.step()
        if wrong == "kem fault":
            await self.step(kem_fault=1)
            await self.failure()
        self.hold = {"kem_result": 1, "share0": shares[0], "share1": shares[1]}
        for _ in range(8000):       # the generator may still collect its seed
            if int(self.exchange.busy.value):
                break
            await self.step(**self.hold)
        self.hold, self.phase = {}, "public"

        scalar, key = await self.compute(1)
        words = [scalar >> 32 * (7 - i) & 0xFFFFFFFF for i in range(8)]
        for at in range(self.used, self.used + 8 * self.attempts + 1):
            if self.words(at + 8)[at:at + 8] == words:
                break
        else:
            assert False, "scalar is not fresh generator output"
        self.used = at + 8

        for _ in range(400):
            s = await self.step()
            if s["challenge_valid"]:
                break
        number = s["challenge_id"]
        assert self.last_id < number <= self.attempts, f"challenge number {number}"
        assert s["public_key"] == key, "device public key"
        self.last_id = number
        binding = sha256(device + public + cipher).digest()
        digest = sha256(b"QuarcH02" + number.to_bytes(8, "big") + pin + binding
                        + key.to_bytes(32, "little") + self.peer.to_bytes(32, "little")).digest()
        # A made-up signature scheme: the stand-in accepts only these bytes.
        if wrong == "signer":
            signer_key = b(1952)
        proof = bytearray(signer_key + shake_256(signer_key + digest).digest(3309))
        good = bytes(proof)
        # Most exchanges jump over the middle of the long byte streams.
        skip = random.random() < 0.9
        if wrong == "signature":
            proof[random.randrange(PROOF - 20 if skip else 1952, PROOF)] ^= 1 << random.randrange(8)
        whole = bytes(proof) + digest
        want = whole[:20] + whole[PROOF - 20:] if skip else whole
        self.phase, at, offered = "proof", 0, 0
        while at < PROOF + 32:
            if skip and at == 20:
                at = PROOF - 20
                self.dut.handshake.pos.value = at
            stall, own = random.random() > fast, at >= PROOF
            self.verifier.stall.value = stall
            self.phase = "verdict" if own else "proof"
            offered = offered or random.random() < fast
            s = await self.step(proof_valid=offered and not own, proof_byte=0 if own else proof[at])
            assert own or s["proof_ready"] == (not stall), "proof stalled"
            if not stall and (own or offered):
                at, offered = at + 1, 0
        assert bytes(self.heard) == want, "verifier got other bytes"
        assert self.heard_last == len(want) - 1, "end of the proof"
        for _ in range(random.choice((0, 30))):
            await self.step()
        verdict = bytes(proof) == good
        self.verifier.verdict.value, self.verifier.finish.value = verdict, 1
        self.verifier.signer.value = big(shake_256(signer_key).digest(32))
        try:
            await self.step()
        finally:
            self.verifier.finish.value = 0
        if wrong in ("signature", "signer"):
            await self.rejected()
        self.phase = "agree"
        self.zero = False
        again, secret = await self.compute(0)
        if wrong == "zero share":
            await self.rejected()
        assert again == scalar, "another scalar for the agreement"
        self.handles += 1
        keys = Session(shares, secret, big(digest))

        # The device signature.
        self.phase = "sign"
        for _ in range(random.choice((0, 5))):
            await self.step()
        for _ in range(3000):
            if (await self.step(sign_ready=1))["sign_i"]:
                break
        else:
            assert False, "no signature request"
        self.phase, statement, got = "message", b"QuarcD02" + digest, bytearray()
        while len(got) < 40:
            taking = random.random() < fast
            s = await self.step(message_ready=taking)
            assert s["message_valid"] and s["message_byte"] == statement[len(got)], "statement"
            assert s["message_last"] == (len(got) == 39), "statement end"
            if taking:
                got.append(s["message_byte"])
        self.phase, answer, i, offered = "signature", b(3309), 0, 0
        end = random.randrange(20 if skip else 3308) if wrong == "short response" else None
        while i < 3309:
            if skip and i == 20:
                i = 3289
                self.dut.pos.value = i
            offered = offered or random.random() < fast
            taking = random.random() < fast
            last = i == 3308
            if i == end or wrong == "long response":
                last = i == end
            s = await self.step(signature_valid=offered, signature_last=offered and last, signature_byte=answer[i], response_ready=taking)
            if offered and last != (i == 3308):
                assert not s["response_valid"] and not s["signature_ready"], "passed a badly framed byte"
                await self.failure()
            assert s["response_valid"] == offered, "response"
            assert not offered or (s["response_byte"], s["response_last"]) == (answer[i], i == 3308), "response byte"
            assert s["signature_ready"] == taking
            if offered and taking:
                i, offered = i + 1, 0

        # Confirmation in both directions.
        self.phase = "finish"
        taken = False
        for _ in range(2000):
            taken = random.random() < 0.3
            s = await self.step(finish_ready=taken)
            if s["finish_valid"]:
                serial = s["finish_iv"]
                assert serial >= self.serial and (serial == self.serial or not self.exact), f"finish serial {serial}"
                assert s["finish_tag"] == big(keys.tx.tag(serial.to_bytes(12, "big"), b"", b"")), "finish tag"
                if taken:
                    break
        else:
            assert False, "no finish tag"
        self.serial, self.exact = serial + 1, True
        self.phase = "confirm"
        tag = big(keys.rx.tag(bytes(12), b"", b""))
        if wrong == "tag":
            tag ^= 1 << random.randrange(128)
        for _ in range(random.choice((0, 0, 50))):
            await self.step()
        for _ in range(600):
            if (await self.step(confirm_valid=1, confirm_tag=tag))["confirm_ready"]:
                break
        else:
            assert False, "never ready for the confirmation"
        self.phase = "confirming"
        for _ in range(600):
            await self.step_until_open(wrong == "tag")
            if self.phase != "confirming":
                break
        else:
            assert False, "confirmation never finished"
        return keys

    async def step_until_open(self, bad):
        """Watch for the first open clock without driving anything."""
        gcm = self.dut.packets.packets.engine
        done, error = int(gcm.done.value), int(gcm.error.value)
        await self.step()
        if error:
            assert bad, "refused a good confirmation"
            await self.failure()
        if done:
            assert not bad, "accepted a wrong confirmation"
            self.phase, self.age = "connected", None

    async def rejected(self):
        """A handshake error takes one more clock to reach the channel."""
        self.phase = "verdict"
        await self.step()
        await self.failure()

    async def listen(self):
        """Record what reaches the verifier."""
        v = self.verifier
        while True:
            await RisingEdge(self.dut.clk)
            if int(v.start.value) and int(v.idle.value):
                self.heard, self.heard_last = bytearray(), None
            elif int(v.valid.value) and int(v.ready.value):
                if int(v.last.value):
                    self.heard_last = len(self.heard)
                self.heard.append(int(v.octet.value))

    async def rest(self):
        """Idle until about the clock where the last packet would have expired."""
        now = get_sim_time("step") // self.clock
        left = self.started + self.packet_limit - now + random.choice((-2, -1, 0, 1, 20))
        if left < 2:
            return
        self.drive({"raw_valid": 0})
        lost = FallingEdge(self.dut.connected)
        first = await First(ClockCycles(self.dut.clk, left), lost)
        assert first is not lost and int(self.dut.connected.value), "idle session closed"
        assert not int(self.dut.error.value), "idle session reported an error"
        await FallingEdge(self.dut.clk)
        self.cover["packet", "after a rest"] += 1

    async def packet(self, keys):
        """One application packet, its deadline or its cancellation."""
        reading = random.getrandbits(1)
        for _ in range(40):
            if (await self.step(decrypt=reading))["ready"]:
                break
        else:
            assert False, "packet engine never ready"
        body, aad = random.randbytes(random.randrange(1, 60)), random.randbytes(random.randrange(1, 20))
        kind = random.choice(("good", "good", "abort", "deadline", "handle", "replay"))
        serial = keys.floor if reading else self.serial
        if kind == "replay":
            reading, serial = 1, 0      # the confirmation record
        gcm = keys.rx if reading else keys.tx
        iv = serial.to_bytes(12, "big")
        out = gcm.crypt(iv, body)
        tag = big(gcm.tag(iv, aad, body if reading else out))
        handle = self.handles + (kind == "handle")
        s = await self.step(start=1, decrypt=reading, requested_handle=handle, rx_iv=serial, expected_tag=tag,
                            aad_bytes=len(aad), data_bytes=len(body))
        self.started = get_sim_time("step") // self.clock
        assert s["handle"] == self.handles, "handle"
        denied = kind in ("handle", "replay")
        assert s["issued"] == (not reading and not denied)
        if s["issued"]:
            assert s["tx_iv"] == self.serial, "transmit serial"
            self.serial += 1
        if denied:
            assert (await self.step())["error"], f"accepted a wrong {kind}"
            self.cover["packet", kind] += 1
            return
        self.phase, age = "packet", 0
        beats = [(1, i == len(blocks(aad)) - 1, x) for i, x in enumerate(blocks(aad))]
        beats += [(0, i == len(blocks(body)) - 1, x) for i, x in enumerate(blocks(body))]
        want = [big(x) for x in blocks(out)] + ([] if reading else [tag])
        stop = random.randrange(len(beats) + 1) if kind in ("abort", "deadline") else None
        got = []
        while len(got) < len(want):
            at = len(beats)
            if stop == at:
                if kind == "abort":
                    await self.step(abort_op=1)
                else:
                    while age < self.packet_limit:
                        s = await self.step()
                        assert not s["error"] and not s["done"]
                        if reading and s["out_valid"]:
                            keys.floor = serial + 1     # shown is spent
                        age += 1
                    await self.step(in_valid=1, out_ready=1)
                s = await self.step()
                assert s["error"], f"no error after {kind}"
                self.cover["packet", kind] += 1
                self.phase = "connected"
                return
            if beats:
                s = await self.step(in_valid=1, in_aad=beats[0][0], in_last=beats[0][1], in_data=big(beats[0][2]))
                if s["in_ready"]:
                    beats.pop(0)
            else:
                taking = random.getrandbits(1)
                s = await self.step(out_ready=taking)
                if s["out_valid"]:
                    assert s["out_data"] == want[len(got)], "packet data"
                    if reading:
                        keys.floor = serial + 1
                    if taking:
                        got.append(s["out_data"])
            age += 1
            assert age < self.packet_limit, "packet took too long"
        assert (await self.step())["done"], "no completion"
        self.phase = "connected"
        self.cover["packet", "received" if reading else "sent"] += 1

    async def attempt(self, missing):
        """One exchange with a random problem, or aimed at a missing goal."""
        wrong = None
        self.plan, self.age, self.phase = None, None, "idle"
        pick = random.random()
        aim = random.choice(missing) if missing else ("",)
        if aim[0] == "cut":
            self.plan = (aim[1], aim[2], 0.005 if aim[1] == "collect" else 0.1)
        elif aim[0] == "silence":
            self.plan = (aim[1], "silence", 0.3)
        elif aim[0] == "wrong":
            wrong = aim[1]
        elif pick < 0.25:
            self.wrongs = self.wrongs or random.sample(WRONG, len(WRONG))
            wrong = self.wrongs.pop()
        elif pick < 0.30:
            self.silent = self.silent or random.sample(SILENT, len(SILENT))
            self.plan = (self.silent[-1], "silence", 0.05)
        elif pick < 0.95:
            self.todo = self.todo or random.sample([(p, c) for p in PHASES for c in CUTS], len(PHASES) * len(CUTS))
            place, kind = random.choice(self.todo)
            rate = {"collect": 0.0005, "proof": 0.01, "signature": 0.01, "message": 0.05, "packet": 0.01}
            self.plan = (place, kind, rate.get(place, random.choice((0.05, 0.3, 1))))
        try:
            keys = await self.negotiate(wrong)
            assert not wrong, f"accepted a wrong {wrong}"
            self.cover["exchange", "connected"] += 1
            keys.floor = 1
            for _ in range(random.choice((1, 3, 12))):
                for _ in range(random.choice((0, 5))):
                    await self.step()
                if self.plan is None and random.random() < 0.6:
                    await self.rest()
                await self.packet(keys)
            self.plan = ("connected", "close", 1)
            await self.step()
        except Cut:
            if wrong:
                self.cover["wrong", wrong] += 1
            # A cancelled exchange may have spent a serial or a handle unseen.
            self.exact = False
            self.handles = int(self.dut.packets.slot.serial.value)
        finally:
            self.exchange.good.value = self.exchange.bad.value = self.verifier.finish.value = 0


def goals():
    want = {("cut", p, c) for p in PHASES for c in CUTS} | {("wrong", w) for w in WRONG}
    want |= {("silence", p) for p in SILENT} | {("exchange", "connected")}
    return want | {("packet", k) for k in ("sent", "received", "abort", "deadline", "handle", "replay", "after a rest")}


@cocotb.test()
async def random_traffic(dut):
    """Run until the exchange budget is spent, then require every goal."""
    assert check(os.environ["X25519_VECTORS"])
    b = Bench(dut)
    dut.por_n.value = dut.rst_n.value = 0
    for pin in (b.exchange.good, b.exchange.bad, b.verifier.stall, b.verifier.finish, b.verifier.verdict):
        pin.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    cocotb.start_soon(b.listen())
    for _ in range(3):
        await FallingEdge(dut.clk)
    count = int(os.environ.get("EXCHANGES", "100"))
    for n in range(4 * count):
        missing = sorted((g for g in goals() if b.cover[g] <= 0), key=str)
        if n >= count and not missing:
            break
        await b.attempt(missing if n >= count else [])
    for key in sorted(b.cover, key=str):
        dut._log.info("%6d  %s", b.cover[key], " / ".join(key))
    if os.environ.get("GOALS") == "0":
        dut._log.info("goals not reached: %s", missing)
        return
    assert not missing, f"never reached: {missing}"
