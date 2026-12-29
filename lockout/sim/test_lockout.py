# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""Lets the program of the cartridge's lockout chip answer a console.

    python3 test_lockout.py PROGRAM.hex EEPROM.hex [rounds of the long run]
"""

import sys

from avr import Avr, load_hex
from lock import CLOCKS, LATE_STEPS, REGIONS, Lock

DOUT, DIN, RESET, LED = 0, 1, 2, 4
EEPROM_REGION = {"3193": 0, "3197": 32, "3195": 64, "3196": 96}


class Console:
    """The lock on one side, the simulated ATtiny13A on the other."""

    def __init__(self, flash, eeprom, region):
        self.region = REGIONS[region]
        self.late = LATE_STEPS.get(region, 0) * CLOCKS
        self.start = 0                  # clock at which the reset line falls
        self.high_from = None
        self.din = []                   # (from, to), sorted: the lock sends a one
        self.din_at = 0
        self.edges = [(0, 0)]           # (clock, level) of the cartridge's wire
        self.avr = Avr(flash, eeprom, self.pins, self.port)

    def pins(self, t):
        level = 0
        if self.high_from is not None and self.high_from <= t < self.start:
            level |= 1 << RESET
        while self.din_at < len(self.din) and self.din[self.din_at][1] <= t:
            self.din_at += 1
        if self.din_at < len(self.din) and self.din[self.din_at][0] <= t:
            level |= 1 << DIN
        return level

    def port(self, t, value):
        level = value >> DOUT & 1
        if level != self.edges[-1][1]:
            self.edges.append((t, level))

    def reading_window(self, first, bit):
        """The clocks, counted from `first`, between which the cartridge's wire
        shows `bit`, looking eight clocks to either side of the lock's step."""
        def level(t):
            now = self.edges[0][1]
            for at, value in self.edges:
                if at <= t:
                    now = value
            return now
        good = [t for t in range(-8, CLOCKS + 8) if level(first + t) == bit]
        # The stretch that contains the end of the step.
        if CLOCKS - 1 not in good:
            return None
        low = high = CLOCKS - 1
        while low - 1 in good:
            low -= 1
        while high + 1 in good:
            high += 1
        return low, high

    def play(self, seed, rounds, phase=0, before=2000):
        """One start of the console. Returns the number of rounds that went well,
        up to `rounds`, and the clocks of the lock's reading step (0 to 3 are
        inside it) between which every bit of the cartridge was right."""
        # The reset line is high for three steps, at any place in the clock
        # counting of the program's waiting loop.
        self.high_from = self.avr.t + before + phase
        self.start = self.high_from + 3 * CLOCKS
        start = self.start + self.late
        self.din, self.din_at, self.edges = [], 0, self.edges[-1:]
        # The lock's wire is high for a while as it starts.
        self.din.append((start + 3 * CLOCKS, start + 11 * CLOCKS))
        for step, bit in Lock.SEED_STEPS:
            if seed >> bit & 1:
                self.din.append((start + step * CLOCKS, start + (step + 3) * CLOCKS))
        low, high = -99, 99
        for done, (step, from_lock, from_key) in enumerate(Lock(seed, *self.region).rounds()):
            if done == rounds:
                break
            if from_lock:
                self.din.append((start + step * CLOCKS, start + (step + 3) * CLOCKS))
            first = start + (step + 1) * CLOCKS
            while self.avr.t < first + 40:
                self.avr.step()
            window = self.reading_window(first, from_key)
            if not window:
                return done, (low, high)
            low, high = max(low, window[0]), min(high, window[1])
            self.edges = self.edges[-1:]
        self.seconds = (self.avr.t - start) / 4_000_000
        return rounds, (low, high)

    def pause(self, clocks):
        """The time until somebody presses Reset."""
        self.high_from = None
        until = self.avr.t + clocks
        while self.avr.t < until:
            self.avr.step()


def main():
    flash, eeprom = load_hex(sys.argv[1]), load_hex(sys.argv[2])
    long_run = int(sys.argv[3]) if len(sys.argv) > 3 else 40_000
    ok = True

    def report(text, passed):
        nonlocal ok
        ok = ok and passed
        print(("ok      " if passed else "FAILED  ") + text, flush=True)

    rounds = 600
    for region in REGIONS:
        bad, low, high = [], -99, 99
        for seed in range(16):
            for phase in range(3):
                console = Console(flash, {0: EEPROM_REGION[region]}, region)
                good, window = console.play(seed, rounds, phase)
                low, high = max(low, window[0]), min(high, window[1])
                if good < rounds:
                    bad.append((seed, phase, good))
        report(f"{region}: 16 numbers x 3 clock phases, {rounds} rounds each; the lock may read "
               f"from clock {low} to {high} of its step (0 to 3)"
               + (f"; bad (number, phase, rounds): {bad[:6]}" if bad else ""), not bad)

    # The test must be able to fail: a console of another region.
    console = Console(flash, {0: EEPROM_REGION["3195"]}, "3193")
    good, _ = console.play(5, rounds)
    report(f"a wrong region is noticed (after {good} rounds)", good < 20)

    console = Console(flash, eeprom, "3193")
    good, _ = console.play(5, long_run)
    report(f"as delivered in an American console: {good} of {long_run} rounds"
           + (f", {console.seconds:.1f} s" if good == long_run else ""), good == long_run)

    # A chip set to another region finds the right one while somebody presses
    # Reset, and remembers it.
    for region in REGIONS:
        console = Console(flash, eeprom, region)
        presses = 0
        while presses < 30 and console.play(presses * 7 & 15, rounds)[0] < rounds:
            presses += 1
            console.pause(400_000)
        found = presses < 30
        again = Console(flash, dict(enumerate(console.avr.eeprom)), region)
        remembered = again.play(3, rounds)[0] == rounds
        report(f"{region}, with the EEPROM as delivered: right after {presses} presses of Reset, "
               f"{'remembered' if remembered else 'NOT remembered'} when switched on again",
               found and remembered)
    print("ok" if ok else "FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
