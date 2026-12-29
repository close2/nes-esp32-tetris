# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""The ESP32's side of the link, as firmware/src/cartridge.toit does it."""

MAX_PAYLOAD = 56
NOP, HELLO, ERASE, WRITE, READ, SUM, SELECT, START = range(8)
PRG, CHR = 0, 1
SECOND = 1789773        # CPU cycles


def crc8(data):
    crc = 0xFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def crc16(data, crc=0xFFFF):
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


class NoAnswer(Exception):
    pass


class LoaderError(Exception):
    pass


class Cartridge:
    def __init__(self, console):
        self.c = console
        self.sequence = 0
        self.pending = None

    def exchange(self, command, timeout=3 * SECOND, attention=None):
        esp = self.c.esp
        # Toit needs a moment between two transactions; READY is low meanwhile.
        self.c.run(100)
        esp.arm(command)
        if attention is not None:       # ATTN rises once the command waits
            self.c.attn_in = attention
        if not self.c.run_until(lambda: esp.rx is not None, timeout):
            esp.armed = False
            raise NoAnswer()
        return esp.rx

    def post(self, command, a=0, b=0, c=0, payload=b"", attention=None, timeout=3 * SECOND):
        self.sequence = (self.sequence + 1) & 0xFF
        frame = [command, self.sequence, a, b, c, len(payload), *payload]
        frame.append(crc8(frame))
        report = self.exchange(frame, timeout, attention)
        if report[0] != 0xA5:
            raise NoAnswer()
        if self.pending is not None:
            if report[1] != self.pending:
                raise LoaderError("the loader lost a command")
            if report[2] != 0:
                raise LoaderError("status %d" % report[2])
        self.pending = self.sequence
        return report

    def flush(self):
        return self.post(NOP)

    def call(self, command, a=0, b=0, c=0, payload=b""):
        self.post(command, a, b, c, payload)
        return self.flush()

    def take_over(self, delay=1, attempts=3):
        """Returns (loader version, selected slot); self.attempts says how many tries it took."""
        for attempt in range(1, attempts + 1):
            self.pending = None
            self.attempts = attempt
            try:
                self.post(HELLO, attention=delay, timeout=SECOND)
                report = self.flush()
                return report[4], report[5]
            except (NoAnswer, LoaderError):
                if attempt == attempts:
                    raise
            finally:
                self.c.attn = 0
                self.c.attn_in = None
            self.c.run(SECOND // 20)

    def erase(self, target, slot):
        for sector in range(8):
            self.post(ERASE, target << 7 | slot, sector)
        self.flush()

    def write(self, target, slot, data):
        assert len(data) == 32768
        for at in range(0, 32768, MAX_PAYLOAD):
            chunk = data[at:at + MAX_PAYLOAD]
            if any(b != 0xFF for b in chunk):
                self.post(WRITE, target << 7 | slot, at >> 8, at & 0xFF, chunk)
        self.flush()
        if self.checksum(target, slot) != crc16(data):
            raise LoaderError("the flash does not hold what was written")

    def checksum(self, target, slot):
        report = self.call(SUM, target << 7 | slot)
        return report[4] << 8 | report[5]

    def read(self, target, slot, start, end):
        out = bytearray()
        for at in range(start, end, MAX_PAYLOAD):
            n = min(MAX_PAYLOAD, end - at)
            report = self.call(READ, target << 7 | slot, at >> 8, at & 0xFF, bytes([n]))
            out += bytes(report[4:4 + n])
        return bytes(out)

    def select(self, slot, control):
        self.call(SELECT, slot, control)

    def start(self, slot, control):
        self.post(START, slot, control)
        self.pending = None
