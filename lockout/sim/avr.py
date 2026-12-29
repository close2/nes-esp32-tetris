# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""An ATtiny13A that counts clocks: the instructions that avrciczz uses.

Clock counts are those of the instruction set manual for this core. Any other
instruction raises an error rather than being guessed.
"""

PINB, DDRB, PORTB, EECR, EEDR, EEARL = 0x16, 0x17, 0x18, 0x1C, 0x1D, 0x1E
EERE, EEWE, EEMWE = 1, 2, 4


def load_hex(path):
    """The bytes of an Intel hex file as {address: byte}."""
    memory = {}
    with open(path) as lines:
        for line in lines:
            line = line.strip()
            if not line:
                continue
            record = bytes.fromhex(line[1:])
            if sum(record) & 0xFF:
                raise ValueError(f"checksum error in {path}: {line}")
            if record[3] == 0:
                address = record[1] << 8 | record[2]
                for i, value in enumerate(record[4:4 + record[0]]):
                    memory[address + i] = value
    return memory


class Avr:
    """`read_pins(t)` gives the levels of port B at clock t; `on_port(t, value)`
    is told when the program changes the port."""

    def __init__(self, flash, eeprom, read_pins, on_port):
        data = bytearray(b"\xff" * 1024)
        for address, value in flash.items():
            data[address] = value
        self.flash = data
        self.words = [data[i] | data[i + 1] << 8 for i in range(0, 1024, 2)]
        self.eeprom = bytearray(b"\xff" * 64)
        for address, value in eeprom.items():
            self.eeprom[address] = value
        self.read_pins, self.on_port = read_pins, on_port
        self.r = [0] * 32
        self.mem = bytearray(0xA0)   # 0x00-0x5F are registers and I/O, unused here
        self.io = bytearray(64)
        self.pc = self.t = 0
        self.z = self.c = 0
        self.eeprom_busy_until = 0

    def _in(self, a):
        if a == PINB:
            # The synchroniser of the pin shows the level of the clock before.
            return self.read_pins(self.t - 1)
        if a == EECR:
            return self.io[EECR] & ~EEWE | (EEWE if self.t < self.eeprom_busy_until else 0)
        return self.io[a]

    def _out(self, a, value, end):
        old, self.io[a] = self.io[a], value
        if a == PORTB and old != value:
            self.on_port(end, value)
        elif a == EECR:
            if value & EERE:
                self.io[EEDR] = self.eeprom[self.io[EEARL] & 63]
                self.io[EECR] &= ~EERE
                self.t += 4          # the core stands still while it reads
            if value & EEWE and old & EEMWE:
                self.eeprom[self.io[EEARL] & 63] = self.io[EEDR]
                self.eeprom_busy_until = self.t + 13600   # 3.4 ms at 4 MHz
                self.io[EECR] = 0

    def _load(self, a):
        if not 0x60 <= a < 0xA0:
            raise RuntimeError(f"read of ${a:02x} at pc {self.pc:#x}")
        return self.mem[a]

    def _store(self, a, value):
        if not 0x60 <= a < 0xA0:
            raise RuntimeError(f"write of ${a:02x} at pc {self.pc:#x}")
        self.mem[a] = value

    def _skip(self):
        two = self.words[self.pc] & 0xFC0F == 0x9000   # lds, sts
        self.pc += 2 if two else 1
        self.t += 2 if two else 1

    def step(self):
        op = self.words[self.pc]
        here = self.pc
        self.pc += 1
        r = self.r
        n = 1
        d, s = op >> 4 & 31, op >> 5 & 16 | op & 15
        hi, k = (op >> 4 & 15) + 16, op >> 4 & 0xF0 | op & 15
        top = op >> 12
        if op == 0:
            pass
        elif top == 0xE:
            r[hi] = k
        elif top == 0x3:
            v = r[hi] - k
            self.z, self.c = v == 0, v < 0
        elif top == 0x7:
            r[hi] &= k
            self.z = r[hi] == 0
        elif top == 0x6:
            r[hi] |= k
            self.z = r[hi] == 0
        elif op & 0xFC00 == 0x0C00:
            v = r[d] + r[s]
            r[d], self.c = v & 0xFF, v > 0xFF
            self.z = r[d] == 0
        elif op & 0xFC00 == 0x1400:
            v = r[d] - r[s]
            self.z, self.c = v == 0, v < 0
        elif op & 0xFC00 == 0x2400:
            r[d] ^= r[s]
            self.z = r[d] == 0
        elif op & 0xFC00 == 0x2C00:
            r[d] = r[s]
        elif op & 0xFE0F == 0x940A:
            r[d] = r[d] - 1 & 0xFF
            self.z = r[d] == 0
        elif op & 0xFE0F == 0x9403:
            r[d] = r[d] + 1 & 0xFF
            self.z = r[d] == 0
        elif top == 0xC:
            self.pc = here + 1 + ((op & 0xFFF ^ 0x800) - 0x800) & 0x1FF
            n = 2
        elif op & 0xF800 == 0xF000:                      # brbs, brbc
            bit = op & 7
            if bit > 1:
                raise RuntimeError(f"branch on flag {bit} at {here:#x}")
            flag = self.z if bit else self.c
            if bool(flag) != bool(op & 0x400):
                self.pc = here + 1 + ((op >> 3 & 127 ^ 64) - 64)
                n = 2
        elif op & 0xF800 == 0xB000:
            r[d] = self._in(op >> 5 & 48 | op & 15)
        elif op & 0xF800 == 0xB800:
            self._out(op >> 5 & 48 | op & 15, r[d], self.t + 1)
        elif op & 0xFD00 == 0x9800:                      # cbi, sbi
            a, mask = op >> 3 & 31, 1 << (op & 7)
            n = 2
            old = self.io[a]
            self._out(a, old | mask if op & 0x200 else old & ~mask, self.t + 2)
        elif op & 0xFD00 == 0x9900:                      # sbic, sbis
            if bool(self._in(op >> 3 & 31) >> (op & 7) & 1) == bool(op & 0x200):
                self._skip()
        elif op & 0xFC08 == 0xFC00:                      # sbrc, sbrs
            if bool(r[d] >> (op & 7) & 1) == bool(op & 0x200):
                self._skip()
        elif op & 0xFC0F == 0x9000:                      # lds, sts
            a = self.words[self.pc]
            self.pc += 1
            n = 2
            if op & 0x200:
                self._store(a, r[d])
            else:
                r[d] = self._load(a)
        elif op & 0xFE0F == 0x9005:                      # lpm d, Z+
            z = r[31] << 8 | r[30]
            r[d] = self.flash[z & 1023]
            r[31], r[30] = z + 1 >> 8 & 255, z + 1 & 255
            n = 3
        elif op & 0xFC0F in (0x900C, 0x900D):            # ld, st with X, X+
            x = r[27] << 8 | r[26]
            n = 2
            if op & 0x200:
                self._store(x, r[d])
            else:
                r[d] = self._load(x)
            if op & 1:
                r[27], r[26] = x + 1 >> 8 & 255, x + 1 & 255
        elif op & 0xFE0F == 0x8008:                      # ld d, Y
            r[d] = self._load(r[29] << 8 | r[28])
            n = 2
        elif op & 0xFF00 == 0x9600:                      # adiw
            p = 24 + (op >> 3 & 6)
            v = (r[p + 1] << 8 | r[p]) + (op >> 2 & 48 | op & 15)
            self.c, v = v > 0xFFFF, v & 0xFFFF
            r[p + 1], r[p], self.z = v >> 8, v & 255, v == 0
            n = 2
        else:
            raise RuntimeError(f"unknown instruction {op:04x} at {here:#x}")
        self.t += n
