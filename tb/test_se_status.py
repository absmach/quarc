# SPDX-License-Identifier: Apache-2.0
"""Live hybrid negotiation and authenticated command exchange over SPI."""
import signal
import subprocess
import sys

from channel_host import Bridge, provision, timeout
from quarc_channel import connect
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

    def rejected(self, record, operation="record"):
        # Raw frames let the bench check receiver recovery independently
        # of the production adapter's mandatory reset after link failure.
        try:
            getattr(SPITransport(self.transfer), operation)(record)
        except OSError as exc:
            if str(exc) != "device rejected exchange":
                raise
        else:
            raise AssertionError("unexpected acceptance")


def exercise(proc, soc):
    fixture = Fixture(proc)
    credentials = provision(fixture)
    poll = b"\x10\0\0"
    if soc:
        # Enrollment alone cannot grant negotiation.
        assert fixture.transfer(poll) == bytes(3)
    else:
        for deny in (-2, -5, -6):
            fixture.event(deny)
            assert fixture.transfer(poll) == bytes(3)
    fixture.event(-3)
    fixture.rejected(bytes(16), "confirm")
    fixture.rejected(bytes(32))  # Application data before confirmation.
    spi = SPITransport(fixture.transfer, timeout=800 if soc else 250)
    session = connect(spi, *credentials)
    status = b"\x01\x01\0\0"
    try:
        fixture.rejected(bytes(32), "begin")  # Cannot replace a live session.
        first = session.seal(status)
        fixture.rejected(first[:-1] + bytes([first[-1] ^ 1]))
        assert session.open(spi.record(first)) == b"\x01\x81\x02\x01"
        fixture.rejected(first)
        fixture.rejected(session.seal(b"test"))
        fixture.rejected(session.seal(status[:3]))
        assert read_status(spi, session) == 2

        for revoke in (-1, -2):
            request = b"\x15\0\x20" + session.seal(status)
            assert fixture.transfer(request) == poll + bytes(32)
            for _ in range(10):
                if fixture.transfer(poll) == b"\x12\0\x20":
                    break
            else:
                raise AssertionError("missing pending reply")
            fixture.event(revoke)
            assert fixture.transfer(b"\x1f" + bytes(34)) == bytes(35)
            if revoke == -1:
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
        # Two cores in lockstep simulate slowly on a busy machine.
        signal.alarm(900 if "--soc" in sys.argv else 300)
        try:
            exercise(proc, "--soc" in sys.argv)
        finally:
            signal.alarm(0)
            if proc.poll() is None:
                proc.kill()
    print("PASS QuarcH02 negotiation and authenticated SE status over SPI, rejection, replay and revocation")
