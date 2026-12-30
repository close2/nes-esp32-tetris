# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""A model of the cartridge in a console, exact enough to run the loader.

  Mapper   the CPLD, one call of clock() per CPU cycle; the same rules as
           hardware/cpld/mapper.v (the Verilog test bench replays a trace
           of this model and compares)
  Flash    SST39SF040: command sequences, busy times, writes only clear bits
  Ppu      the registers $2000, $2002, $2006, $2007 and the vertical blank
  Esp      the ESP32 as SPI target, with the READY line
  Console  CPU (py65), memory map, power, NMI

py65 runs whole instructions and does not make the CPU's dummy cycles.  The
mapper is clocked once per memory access; time (flash busy times, pictures,
timeouts) follows the real cycle count of each instruction.
"""

from py65.devices.mpu6502 import MPU

FRAME = 29781           # CPU cycles per picture, NTSC
PROGRAM_CYCLES = 36     # 20 us
ERASE_CYCLES = 44744    # 25 ms
JAM = {0x02, 0x12, 0x22, 0x32, 0x42, 0x52, 0x62, 0x72, 0x92, 0xB2, 0xD2, 0xF2}


class Mapper:
    def __init__(self):
        self.shift = 0x10       # a one marks how far the five bits are
        self.control = 0        # bit 4, bit 1, bit 0 of the MMC1 register
        self.chr0 = 0
        self.chr1 = 0
        self.slot = 0
        self.we = 0
        self.run = 0
        self.sck = 0
        self.mosi = 0
        self.sel = 0            # /CS low
        self.attn_s = 0
        self.attn_d = 0
        self.prev_write = 0

    def clock(self, rw, addr, data, attn):
        """The falling edge of M2 at the end of a cycle."""
        romsel_n = 0 if addr & 0x8000 else 1
        a = (addr >> 13) & 3
        if not rw and not romsel_n and not self.prev_write:
            if data & 0x80:
                self.shift = 0x10
            elif self.shift & 1:
                value = ((data & 1) << 4) | (self.shift >> 1)
                self.shift = 0x10
                if a == 0:
                    self.control = value & 0x13
                elif a == 1:
                    self.chr0 = value & 7
                elif a == 2:
                    self.chr1 = value & 7
                elif not self.run:
                    self.slot = value & 15
                    self.we = value >> 4
            else:
                self.shift = ((data & 1) << 4) | (self.shift >> 1)
        if not rw and romsel_n and a == 3 and not self.run:
            self.mosi = data & 1
            self.sel = 0 if data & 2 else 1
            self.sck = data >> 7
            if data & 4:
                self.run = 1
                self.we = 0
        if self.attn_s and not self.attn_d:      # ATTN rose: the take-over
            self.run = 0
            self.slot = 0
            self.we = 0
        self.attn_d = self.attn_s
        self.attn_s = attn
        self.prev_write = 0 if rw else 1

    def link_selected(self, rw, addr):
        return rw and (addr & 0xE000) == 0x6000 and not self.run

    def chr_bank(self, ppu_addr):
        a12 = (ppu_addr >> 12) & 1
        if self.control & 0x10:
            return self.chr1 if a12 else self.chr0
        return (self.chr0 & 6) | a12


class Flash:
    SIZE = 512 * 1024

    def __init__(self, clock):
        self.mem = bytearray(b"\xff" * self.SIZE)
        self.clock = clock      # returns the current CPU cycle
        self.state = 0
        self.busy_until = 0
        self.busy_value = 0
        self.toggle = 0
        self.fail_programs = False
        self.programs = 0
        self.erases = 0

    def read(self, addr):
        if self.clock() < self.busy_until:
            self.toggle ^= 0x40
            return (self.busy_value & 0x80) | self.toggle
        return self.mem[addr]

    def write(self, addr, data):
        if self.clock() < self.busy_until:
            return
        low = addr & 0x7FFF
        s = self.state
        self.state = 0
        if data == 0xF0 and s != 3:
            return
        if s == 0 and low == 0x5555 and data == 0xAA:
            self.state = 1
        elif s == 1 and low == 0x2AAA and data == 0x55:
            self.state = 2
        elif s == 2 and low == 0x5555 and data == 0xA0:
            self.state = 3
        elif s == 2 and low == 0x5555 and data == 0x80:
            self.state = 4
        elif s == 3:
            if not self.fail_programs:
                self.mem[addr] &= data
            self.programs += 1
            self.busy_until = self.clock() + PROGRAM_CYCLES
            self.busy_value = ~data & 0xFF
        elif s == 4 and low == 0x5555 and data == 0xAA:
            self.state = 5
        elif s == 5 and low == 0x2AAA and data == 0x55:
            self.state = 6
        elif s == 6 and data == 0x30:
            base = addr & ~0xFFF
            self.mem[base:base + 4096] = b"\xff" * 4096
            self.erases += 1
            self.busy_until = self.clock() + ERASE_CYCLES
            self.busy_value = 0


class Esp:
    """The SPI target.  arm() is spi.Target.transfer with READY raised."""
    READY_HOLD = 60     # cycles from the end of a transaction to READY low

    def __init__(self, clock):
        self.clock = clock
        self.tx = []
        self.rx = None
        self.active = False
        self.armed = False
        self.ready_until = None
        self.miso = 0
        self.floating_ready = False   # an ESP32 without program
        self.bits = []
        self.pos = 0
        self.transactions = 0

    def arm(self, command):
        self.tx = list(command) + [0] * (64 - len(command))
        self.rx = None
        self.armed = True
        self.ready_until = None

    @property
    def ready(self):
        if self.floating_ready:
            return 1
        if self.ready_until is not None and self.clock() >= self.ready_until:
            self.armed = False
            self.ready_until = None
        return 1 if self.armed else 0

    def _bit(self):
        if not self.armed or self.pos >= 512:
            return 0
        return (self.tx[self.pos >> 3] >> (7 - (self.pos & 7))) & 1

    def lines(self, sel, sck, mosi, old_sel, old_sck):
        if sel and not old_sel:
            self.active = True
            self.bits = []
            self.pos = 0
            self.miso = self._bit()
        if self.active and sel:
            if sck and not old_sck:
                self.bits.append(mosi)
            if old_sck and not sck:
                self.pos += 1
                self.miso = self._bit()
        if old_sel and not sel and self.active:
            self.active = False
            self.transactions += 1
            n = len(self.bits) // 8
            data = [int("".join(map(str, self.bits[i * 8:i * 8 + 8])), 2) for i in range(n)]
            if self.armed:
                self.rx = data + [0] * (64 - n)
                self.ready_until = self.clock() + self.READY_HOLD


class Ppu:
    def __init__(self, console):
        self.c = console
        self.ctrl = 0
        self.mask = 0
        self.v = 0
        self.w = 0
        self.t = 0
        self.buffer = 0
        self.vblank = 0
        self.next_vblank = FRAME
        self.palette = bytearray(32)
        self.nametable = bytearray(2048)
        self.warm_at = FRAME

    def read(self, reg):
        if reg == 2:
            value = self.vblank << 7
            self.vblank = 0
            self.w = 0
            return value
        if reg == 7:
            addr = self.v & 0x3FFF
            self.v = (self.v + (32 if self.ctrl & 4 else 1)) & 0x7FFF
            if addr >= 0x3F00:
                return self.palette[addr & 31]
            value = self.buffer
            if addr < 0x2000:
                self.buffer = self.c.chr.read(self.c.chr_address(addr))
            else:
                self.buffer = self.nametable[addr & 0x7FF]
            return value
        return 0

    def write(self, reg, data):
        cold = self.c.cycle() < self.warm_at
        if reg == 0 and not cold:
            self.ctrl = data
        elif reg == 1 and not cold:
            self.mask = data
        elif reg == 6 and not cold:
            if self.w == 0:
                self.t = (data & 0x3F) << 8
            else:
                self.v = self.t | data
            self.w ^= 1
        elif reg == 7:
            addr = self.v & 0x3FFF
            self.v = (self.v + (32 if self.ctrl & 4 else 1)) & 0x7FFF
            if addr >= 0x3F00:
                self.palette[addr & 31] = data
            elif addr < 0x2000:
                # /WR reaches the flash only with the write enable; its /CE is A13.
                if self.c.mapper.we:
                    self.c.chr.write(self.c.chr_address(addr), data)
            else:
                self.nametable[addr & 0x7FF] = data


class Console:
    def __init__(self):
        self.cycles = 0
        self.offset = 0
        self.mapper = Mapper()
        self.prg = Flash(self.cycle)
        self.chr = Flash(self.cycle)
        self.esp = Esp(self.cycle)
        self.ppu = Ppu(self)
        self.ram = bytearray(2048)
        self.attn = 0
        self.attn_in = None     # accesses until ATTN rises
        self.trace = None       # a list, if the cycles are recorded
        self.mpu = MPU(memory=self)
        self.jammed = False
        self.undocumented = 0
        self.power_on()

    def cycle(self):
        return self.cycles

    def chr_address(self, ppu_addr):
        return (self.mapper.slot << 15) | (self.mapper.chr_bank(ppu_addr) << 12) | (ppu_addr & 0xFFF)

    # --- the bus, as py65 uses it -------------------------------------------
    def __getitem__(self, addr):
        m = self.mapper
        d7 = None
        if addr < 0x2000:
            value = self.ram[addr & 0x7FF]
        elif addr < 0x4000:
            value = self.ppu.read(addr & 7)
        elif m.link_selected(1, addr):
            d7 = self.esp.miso if m.sel else self.esp.ready
            value = (d7 << 7) | 0x60        # the rest is whatever was on the bus
        elif addr >= 0x8000:
            value = self.prg.read((m.slot << 15) | (addr & 0x7FFF))
        else:
            value = addr >> 8
        self._clock(1, addr, value, d7)
        return value

    def __setitem__(self, addr, value):
        m = self.mapper
        if addr < 0x2000:
            self.ram[addr & 0x7FF] = value
        elif addr < 0x4000:
            self.ppu.write(addr & 7, value)
        elif addr >= 0x8000 and m.we:
            self.prg.write((m.slot << 15) | (addr & 0x7FFF), value)
        self._clock(0, addr, value, None)

    def _clock(self, rw, addr, data, d7):
        m = self.mapper
        old = (m.sel, m.sck)
        ready, miso = self.esp.ready, self.esp.miso
        m.clock(rw, addr, data, self.attn)
        if self.trace is not None:
            self.trace.append((rw, addr, data, self.attn, ready, miso, d7,
                               m.slot, m.we, m.run, m.sck, m.mosi, m.sel,
                               m.control, m.chr0, m.chr1))
        if (m.sel, m.sck) != old:
            self.esp.lines(m.sel, m.sck, m.mosi, *old)
        self.cycles += 1
        if self.attn_in is not None:
            self.attn_in -= 1
            if self.attn_in <= 0:
                self.attn = 1
                self.attn_in = None

    # --- the console --------------------------------------------------------
    def power_on(self):
        """Power-on resets the mapper and the PPU; the flash keeps its content
        but forgets what it was doing."""
        self.mapper.__init__()
        for flash in (self.prg, self.chr):
            flash.state = 0
            flash.busy_until = 0
        self.ppu.__init__(self)
        self.ppu.warm_at = self.cycles + FRAME
        self.ppu.next_vblank = self.cycles + FRAME
        for i in range(2048):
            self.ram[i] = (i * 37 + 11) & 0xFF      # memory starts with anything
        self.reset()

    def reset(self):
        """The Reset button: the CPU only."""
        self.jammed = False
        self.mpu.sp = 0xFD
        self.mpu.p |= 0x04
        self.mpu.pc = self._word(0xFFFC)

    def _word(self, addr):
        return self[addr] | (self[addr + 1] << 8)

    def step(self):
        mpu = self.mpu
        if self.jammed:
            # The CPU hangs, but its clock and with it the mapper go on.
            self._clock(1, 0xFFFF, 0xFF, None)
        else:
            opcode = self._peek(mpu.pc)
            if opcode in JAM:
                self.jammed = True
                return
            if mpu.disassemble[opcode][0] == "???":
                self.undocumented += 1
            mpu.step()
            # Time is the CPU's real cycle count.  Inside an instruction it
            # advances with every bus access, which is never more.
            real = mpu.processorCycles + self.offset
            if real > self.cycles:
                self.cycles = real
            else:
                self.offset += self.cycles - real
        if self.cycles >= self.ppu.next_vblank:
            self.ppu.next_vblank += FRAME
            self.ppu.vblank = 1
            if self.ppu.ctrl & 0x80 and not self.jammed:
                self.nmi()

    def _peek(self, addr):
        if addr < 0x2000:
            return self.ram[addr & 0x7FF]
        if addr >= 0x8000:
            return self.prg.mem[(self.mapper.slot << 15) | (addr & 0x7FFF)]
        return 0xEA

    def nmi(self):
        mpu = self.mpu
        mpu.stPushWord(mpu.pc)
        mpu.stPush((mpu.p | 0x20) & ~0x10)
        mpu.p |= 0x04
        mpu.pc = self._word(0xFFFA)

    def run(self, cycles):
        end = self.cycles + cycles
        while self.cycles < end:
            self.step()

    def run_until(self, condition, limit):
        end = self.cycles + limit
        while self.cycles < end:
            self.step()
            if condition():
                return True
        return False
