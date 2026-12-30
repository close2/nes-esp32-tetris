#!/usr/bin/env python3
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""Runs the loader in the model of nes.py.

  test_loader.py            all tests
  test_loader.py --trace F  also writes the mapper's cycles of the first
                            tests to F, for hardware/cpld/mapper_tb.v
"""

import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from driver import (CHR, PRG, SECOND, Cartridge, LoaderError, NoAnswer, crc16)
from nes import FRAME, Console

BUILD = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build")
LOADER = open(os.path.join(BUILD, "loader.bin"), "rb").read()
GAME = open(os.path.join(BUILD, "toygame.bin"), "rb").read()


def pattern(seed, size=32768):
    rnd = random.Random(seed)
    data = bytearray(rnd.randrange(256) for _ in range(size))
    data[1000:1300] = b"\xff" * 300
    return bytes(data)


def new_console():
    c = Console()
    c.prg.mem[0:65536] = LOADER
    c.power_on()
    return c


def game_runs(c, frames=4):
    before = c.ram[0x10]
    c.run(frames * FRAME)
    return c.mapper.run == 1 and c.ram[0x300] == 0xC3 and c.ram[0x10] != before


def install(cart, slot, prg, chr_):
    for target, data in ((PRG, prg), (CHR, chr_)):
        cart.erase(target, slot)
        cart.write(target, slot, data)


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def test_basic(trace):
    c = new_console()
    if trace:
        c.trace = []
    cart = Cartridge(c)

    # An empty cartridge: the loader waits, with a blue screen.
    c.run(4 * FRAME)
    check(c.mapper.run == 0 and c.ppu.palette[0] == 0x11, "the loader does not wait")
    check(c.mpu.pc < 0x0800, "the loader does not run from RAM")
    check(len(LOADER) == 65536, "the loader file has two slots")

    version, selected = cart.take_over()
    check((version, selected) == (1, 0), "hello: %r" % ((version, selected),))

    # Erasing or writing the loader's own slots is refused.
    for slot in (0, 1):
        for command in (2, 3):
            try:
                cart.call(command, slot, 0, 0, b"\x00" if command == 3 else b"")
                check(False, "command %d for slot %d was not refused" % (command, slot))
            except LoaderError as e:
                check(str(e) == "status 4", str(e))
            cart.pending = None
    check(c.prg.mem[0:65536] == LOADER, "the loader was damaged")

    # A damaged command is reported and does nothing.
    c.run(100)
    c.esp.arm([2, 9, 3, 0, 0, 0, 0x55])
    check(c.run_until(lambda: c.esp.rx is not None, SECOND), "no transaction")
    cart.sequence = 9
    cart.pending = 9
    try:
        cart.flush()
        check(False, "damaged command accepted")
    except LoaderError as e:
        check(str(e) == "status 1", str(e))
    cart.pending = None
    try:
        cart.call(99)
        check(False, "unknown command accepted")
    except LoaderError as e:
        check(str(e) == "status 3", str(e))
    cart.pending = None

    # A short write and read in both chips, across a 4 KB boundary.
    data = bytes(range(40, 90))
    for target in (PRG, CHR):
        cart.erase(target, 5)
        cart.post(3, target << 7 | 5, 0x0F, 0xE0, data)
        cart.flush()
        got = cart.read(target, 5, 0x0FE0, 0x0FE0 + 50)
        check(got == data, "target %d read back %r" % (target, got))
    check(c.prg.mem[5 * 32768 + 0x0FE0:][:50] == data, "PRG not at the right place")
    check(c.chr.mem[5 * 32768 + 0x0FE0:][:50] == data, "CHR not at the right place")
    check(c.mapper.we == 0 and c.mapper.slot == 0, "the slot stayed open")
    if trace:
        steps, c.trace = c.trace, None
        with open(trace, "w") as f:
            for t in steps:
                d7 = "x" if t[6] is None else str(t[6])
                f.write("%d %04x %02x %d %d %d %s %x %d %d %d %d %d %02x %d %d\n" % (
                    t[0], t[1], t[2], t[3], t[4], t[5], d7, *t[7:]))
        print("  trace: %d cycles" % len(steps))

    # A whole image.
    prg, chr_ = GAME, pattern(2)
    install(cart, 3, prg, chr_)
    check(c.prg.mem[3 * 32768:4 * 32768] == prg, "PRG differs")
    check(c.chr.mem[3 * 32768:4 * 32768] == chr_, "CHR differs")
    check(c.prg.mem[0:65536] == LOADER, "the loader was damaged")
    check(all(b == 0xFF for b in c.prg.mem[4 * 32768:5 * 32768]), "another slot was written")
    check(cart.checksum(CHR, 3) == crc16(chr_), "checksum")
    check(cart.read(CHR, 3, 0, 8192) == chr_[:8192], "read")
    check(cart.read(PRG, 3, 0x7000, 0x8000) == prg[0x7000:], "read")

    cart.select(3, 0x10)
    cart.start(3, 0x10)
    check(game_runs(c), "the game does not run")
    check(bytes(c.ram[0x310:0x314]) == chr_[:4], "the game sees other character data")
    check(c.mapper.slot == 3 and c.mapper.we == 0, "wrong slot")
    # Nothing of the loader is left but the launch routine.
    check(all(b == 0 for b in c.ram[0x140:0x1C0]), "memory was not cleared")

    # The game cannot write the flash or change the slot.
    programs = c.prg.programs + c.chr.programs
    c.run(20 * FRAME)
    check(c.mapper.slot == 3 and c.prg.programs + c.chr.programs == programs, "the game wrote")

    # Off and on: the loader starts the selected game without the ESP32.
    c.power_on()
    check(c.run_until(lambda: c.mapper.run, SECOND), "no start after power-on")
    check(game_runs(c) and c.mapper.slot == 3 and c.mapper.control == 0x10, "wrong game")
    # The Reset button restarts the game, not the loader.
    c.reset()
    check(game_runs(c) and c.mapper.slot == 3, "reset")

    # An ESP32 without program (READY floats high) does not stop the game.
    c.esp.floating_ready = True
    c.power_on()
    check(c.run_until(lambda: c.mapper.run, SECOND), "floating READY blocks the start")
    c.esp.floating_ready = False

    # Take-over while the game runs, a second image, and switching.
    version, selected = cart.take_over()
    check(selected == 3, "selected %d" % selected)
    prg2 = bytearray(GAME)
    prg2[0x7000:0x7010] = b"second image    "
    install(cart, 12, bytes(prg2), pattern(7))
    cart.start(3, 0x10)
    check(game_runs(c) and c.mapper.slot == 3, "old game after programming")
    cart.take_over()
    cart.select(12, 0x12)
    cart.start(12, 0x12)
    check(game_runs(c) and c.mapper.slot == 12, "second game")
    check(bytes(c.ram[0x310:0x314]) == pattern(7)[:4], "second game, character data")
    c.power_on()
    check(c.run_until(lambda: c.mapper.run, SECOND), "no start")
    check(c.mapper.slot == 12 and c.mapper.control == 0x12, "selection lost")

    # Selecting nothing: the loader waits after power-on.
    cart.take_over()
    cart.select(0, 0)
    c.power_on()
    c.run(6 * FRAME)
    check(c.mapper.run == 0 and c.ppu.palette[0] == 0x11, "started without selection")

    # A chip that does not take data is reported.
    cart.take_over()
    cart.erase(PRG, 6)
    c.prg.fail_programs = True
    try:
        cart.post(3, 6, 0, 0, b"\x12\x34")
        cart.flush()
        check(False, "failed write not reported")
    except LoaderError as e:
        check(str(e) == "status 2", str(e))
    c.prg.fail_programs = False
    cart.pending = None
    check(c.mapper.we == 0 and c.mapper.slot == 0, "the slot stayed open after a failure")

    # Console off: no answer.
    off = Console()
    try:
        Cartridge(off).take_over()
        check(False, "an empty cartridge answered")
    except NoAnswer:
        pass


def test_record_wraps():
    """The record sector fills up after 2048 selections and is erased."""
    c = new_console()
    cart = Cartridge(c)
    cart.take_over()
    base = 7 * 4096
    for i in range(0, 4096 - 2, 2):                 # as if selected 2047 times
        c.chr.mem[base + i] = 1 + (i // 2) % 15
        c.chr.mem[base + i + 1] = 0x10
    c.power_on()
    cart.take_over()
    erases = c.chr.erases
    cart.select(4, 0x13)
    check(c.chr.erases == erases, "erased too early")
    check(c.chr.mem[base + 4094] == 4, "last pair not written")
    cart.select(9, 0x02)
    check(c.chr.erases == erases + 1, "full record not erased")
    check(bytes(c.chr.mem[base:base + 3]) == b"\x09\x02\xff", "record after wrap")
    c.power_on()
    version, selected = cart.take_over()
    check(selected == 9, "selection after wrap: %d" % selected)


def test_take_over(trials, use_high, seed):
    """Take-overs at random moments of the running game."""
    c = new_console()
    cart = Cartridge(c)
    cart.take_over()
    install(cart, 2, GAME, pattern(3))
    cart.select(2, 0x10)
    cart.start(2, 0x10)
    check(game_runs(c), "the game does not run")
    rnd = random.Random(seed)
    first = later = failed = high = 0
    for _ in range(trials):
        c.ram[0x12] = 1 if use_high else 0
        c.run(rnd.randrange(3 * FRAME))
        if 0xFF00 <= c.mpu.pc:
            high += 1
        try:
            cart.take_over(delay=rnd.randrange(1, 8))
            if cart.attempts == 1:
                first += 1
            else:
                later += 1
        except (NoAnswer, LoaderError):
            failed += 1
            c.power_on()            # somebody switches the console off and on
            cart.take_over()
        check(c.prg.mem[0:65536] == LOADER, "the loader was damaged")
        check(c.prg.mem[2 * 32768:3 * 32768] == GAME, "the game was damaged")
        cart.start(2, 0x10)
        check(game_runs(c), "the game does not run after a take-over")
    return first, later, failed, high


class Interrupted(Exception):
    pass


def test_interrupted(trials, power_cut, seed):
    """Somebody presses Reset, or switches the console off and on, while an image
    is written.  Returns how often the next request worked at once, and how
    often only after (another) press of Reset."""
    c = new_console()
    cart = Cartridge(c)
    cart.take_over()
    install(cart, 2, GAME, pattern(3))
    cart.select(2, 0x10)
    rnd = random.Random(seed)
    at_once = after_reset = 0
    step = c.step
    for i in range(trials):
        cart.take_over()
        end = c.cycles + rnd.randrange(20000, 900000)

        def interrupting_step():
            if c.cycles >= end:
                raise Interrupted()
            step()

        c.step = interrupting_step
        try:
            install(cart, 5, pattern(i), pattern(i + 50))
            check(False, "the image was written before the interruption")
        except Interrupted:
            pass
        c.step = step
        c.esp.armed = c.esp.active = False
        if power_cut:
            c.power_on()
        else:
            c.reset()
        c.run(rnd.randrange(200000))
        try:
            cart.take_over()
            at_once += 1
        except (NoAnswer, LoaderError):
            check(not power_cut, "no take-over after a power cut")
            c.reset()
            c.run(rnd.randrange(200000))
            cart.take_over()
            after_reset += 1
        check(c.prg.mem[0:65536] == LOADER, "the loader was damaged")
        check(c.prg.mem[2 * 32768:3 * 32768] == GAME, "another image was damaged")
        cart.start(2, 0x10)
        check(game_runs(c), "the old game does not run")
    return at_once, after_reset


def main():
    trace = sys.argv[2] if len(sys.argv) > 2 and sys.argv[1] == "--trace" else None
    print("basic")
    test_basic(trace)
    print("record")
    test_record_wraps()
    for use_high in (False, True):
        first, later, failed, high = test_take_over(150, use_high, seed=5)
        print("take-over, game %s the last bytes before the vectors: %d at once, %d after a "
              "retry, %d failed (%d began there)" % (
                  "also runs in" if use_high else "never runs in", first, later, failed, high))
        check(failed == 0, "a take-over failed")
        if not use_high:
            check(later == 0, "a take-over needed a retry")
    for power_cut in (True, False):
        at_once, after_reset = test_interrupted(40, power_cut, seed=11)
        print("%s while writing: the next request worked %d times at once, %d times after "
              "pressing Reset" % ("power cut" if power_cut else "Reset", at_once, after_reset))
    print("ok")


if __name__ == "__main__":
    main()
