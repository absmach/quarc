# SPDX-License-Identifier: Apache-2.0
"""Live hybrid channel with the post-confirmation application port on SPI."""
import signal
import subprocess
import sys

from channel_host import Bridge, negotiate, timeout
from quarc_spi import SPITransport, read_status


class Fixture(Bridge):
    def transfer(self, frame):
        self.proc.stdin.write(f"{len(frame)} ")
        self.send(frame)
        return self.read("spi", len(frame))

    def event(self, code):
        self.proc.stdin.write(f"{code}\n")
        self.proc.stdin.flush()
        if code:
            self.read("event", 0)

    def rejected(self, record):
        # Raw frames let the bench check receiver recovery independently
        # of the production adapter's mandatory reset after link failure.
        try:
            SPITransport(self.transfer).record(record)
        except OSError as exc:
            if str(exc) != "device rejected exchange":
                raise
        else:
            raise AssertionError("unexpected acceptance")


def exercise(proc):
    fixture = Fixture(proc)
    session = negotiate(fixture)
    spi = SPITransport(fixture.transfer)
    status = b"\x01\x01\0\0"
    try:
        first = session.seal(status)
        fixture.rejected(first[:-1] + bytes([first[-1] ^ 1]))
        assert session.open(spi.record(first)) == b"\x01\x81\x02\x01"
        fixture.rejected(first)
        fixture.rejected(session.seal(b"test"))
        fixture.rejected(session.seal(status[:3]))
        assert read_status(spi, session) == 2

        poll = b"\x10\0\0"
        for revoke in (-1, -2, -5, -6, -4):
            request = b"\x15\0\x20" + session.seal(status)
            assert fixture.transfer(request) == poll + bytes(32)
            for _ in range(10):
                if fixture.transfer(poll) == b"\x12\0\x20":
                    break
            else:
                raise AssertionError("missing pending reply")
            fixture.event(revoke)
            assert fixture.transfer(b"\x1f" + bytes(34)) == bytes(35)
            if revoke != -4:
                fixture.event(-3)
                assert fixture.transfer(poll) == poll
        fixture.event(0)
    finally:
        session.close()
    output = proc.stdout.read()
    if proc.wait() or "PASS channel complete" not in output:
        raise RuntimeError(output[:200])


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    with subprocess.Popen([sys.argv[1], "+host"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as proc:
        signal.alarm(300)
        try:
            exercise(proc)
        finally:
            signal.alarm(0)
            if proc.poll() is None:
                proc.kill()
    print("PASS authenticated SE status over SPI, rejection, replay and revocation")
