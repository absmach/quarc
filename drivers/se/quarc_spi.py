# SPDX-License-Identifier: Apache-2.0
"""Experimental SE SPI v1 framing. The caller supplies one bounded transfer per CS."""
from collections.abc import Callable, Container
from math import isfinite
from time import monotonic


class SPITransport:
    """Exclusive blocking link for quarc_channel.connect and sealed records."""

    def __init__(self, transfer: Callable[[bytes], bytes], timeout: float = 2.0):
        if not isfinite(timeout) or timeout <= 0:
            raise ValueError("invalid SPI timeout")
        self.transfer = transfer
        self.timeout = timeout
        self._usable = True

    def _exchange(self, kind: int, data: bytes, request: Container[int],
                  response: Container[int]) -> bytes:
        if not self._usable:
            raise RuntimeError("reset transport and channel before reuse")
        if len(data) not in request:
            raise ValueError("invalid SPI request length")
        # A lost response leaves delivery uncertain. Never repeat a command.
        self._usable = False
        deadline = monotonic() + self.timeout

        def run(frame: bytes) -> bytes:
            if monotonic() >= deadline:
                raise TimeoutError("SPI transaction expired")
            answer = self.transfer(frame)
            if monotonic() >= deadline:
                raise TimeoutError("SPI transaction expired")
            if len(answer) != len(frame):
                raise OSError("short SPI transfer")
            return answer

        if run(bytes([kind]) + len(data).to_bytes(2, "big") + data) != b"\x10\0\0" + bytes(len(data)):
            raise OSError("device not ready")
        while True:
            header = run(b"\x10\0\0")
            if header != b"\x11\0\0":
                break
        if header == b"\x1e\0\0":
            if run(b"\x1f\0\0") != header:
                raise OSError("inconsistent rejection")
            raise OSError("device rejected exchange")
        size = int.from_bytes(header[1:], "big")
        if header[0] != 0x12 or size not in response:
            raise OSError("invalid SPI response")
        reply = run(b"\x1f" + bytes(size + 2))
        if reply[:3] != header:
            raise OSError("SPI response changed")
        self._usable = True
        return reply[3:]

    def begin(self, ephemeral: bytes) -> bytes:
        return self._exchange(0x11, ephemeral, (32,), (1184,))

    def challenge(self, ciphertext: bytes) -> bytes:
        return self._exchange(0x12, ciphertext, (1088,), (40,))

    def authenticate(self, proof: bytes) -> tuple[bytes, bytes]:
        data = self._exchange(0x13, proof, (5261,), (3337,))
        return data[:3309], data[3309:]

    def confirm(self, tag: bytes) -> None:
        if self._exchange(0x14, tag, (16,), (1,)) != b"\0":
            self._usable = False
            raise OSError("invalid transport acknowledgement")

    def record(self, sealed: bytes) -> bytes:
        return self._exchange(0x15, sealed, range(28, 4125), range(28, 4125))


def read_status(link: SPITransport, session) -> int:
    """Return the authenticated lifecycle code for the Locked-only v1 endpoint."""
    try:
        reply = session.open(link.record(session.seal(b"\x01\x01\0\0")))
        if reply != b"\x01\x81\x02\x01":
            raise ValueError("unexpected SE status")
        return reply[2]
    except Exception:
        session.close()
        raise
