# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""The lockout chip in the console ("the lock"), as bits on two wires.

Written from the public analysis of the chip (hackmii.com, "The weird and
wonderful CIC", and nesdev.org), not from the program under test.

Both chips run from one 4 MHz clock and do one step in four clocks. They
calculate two streams of bits; in each round each sends a bit of its own
stream and checks the other's. Sixteen nibbles belong to each stream. After
up to 15 rounds both sets are mixed up ("mangled"), which takes a time that
depends on the numbers, so a chip that calculates wrongly also gets out of
step.

Step numbers count from the moment the lock releases the reset line of the
cartridge's chip.
"""

CLOCKS = 4   # per step

# Nibbles 1 to 15 of the lock's stream, and 2 to 15 of the key's. Nibble 1 of
# the key's stream is the number the lock chooses at every start.
REGIONS = {
    "3193": ("1952F2871981115", "95212171985715"),   # USA, Canada
    "3195": ("F7BEF027DF8EE95", "7BD3017E67A715"),   # most of Europe
    "3196": ("E6AD7027E67EEEA", "6ADCFE8E67A715"),   # Asia
    "3197": ("358937288685EEB", "79AA1685891517"),   # UK, Italy, Australia
}

# The program under test begins five steps later for the 3197 than for the
# others. I have no second source for that: for the 3197 this model follows the
# program, so a pass says nothing about when a real 3197 starts.
LATE_STEPS = {"3197": 5}


def mangle(m):
    """Mixes one set of nibbles in place and returns the steps it takes."""
    steps = 2
    x = m[15]
    while True:
        m[1] = m[1] + x + 1 & 15
        old2, m[2] = m[2], ~(m[1] + m[2] + 1) & 15
        a = old2 + m[3] + 1
        i = 3
        if a < 16:
            a, m[3] = m[3], a
            i = 4
        a &= 15
        m[i] = m[i] + a & 15
        a = m[i]
        i += 1
        a, m[i] = m[i], a + m[i] & 15
        i += 1
        a += 8
        if a < 16:
            a += m[i]
        a, m[i] = m[i], a & 15
        i += 1
        steps += 20
        while i < 16:
            m[i] = m[i] + a + 1 & 15
            a = m[i]
            i += 1
            steps += 6
        steps += 3          # is there another pass?
        if x == 0:
            return steps
        steps += 1
        x -= 1


class Lock:
    """The timetable of one start with the random number `seed`.

    `sent` lists (first clock, last clock, bit) for what the lock puts on its
    wire; `rounds()` yields what it expects from the cartridge.
    """

    # Steps at whose end the lock puts a bit of the random number on the wire,
    # and the bit's place in it. It stays for three steps.
    SEED_STEPS = ((33, 3), (48, 0), (63, 1), (78, 2))

    def __init__(self, seed, lock, key):
        self.lock = [0] + [int(c, 16) for c in lock]
        self.key = [0, seed] + [int(c, 16) for c in key]
        self.seed = seed

    def rounds(self):
        """Yields (step, bit from the lock, bit from the key). The bits go on the
        wires at the end of `step`, the lock reads during step + 2 and both
        leave the wires at the end of step + 3."""
        base = 0      # the step before the round that starts at 157
        x = 1
        while True:
            yield base + 200, self.lock[x] & 1, self.key[x] & 1
            x += 1
            if x < 16:
                base += 79
                continue
            # 233 is the last step of the test for the 16th round.
            now = base + 233 + 18 + 2 + 1 + 2
            now += mangle(self.lock)
            now += 1
            now += mangle(self.key)
            now += 4
            x = self.key[7]
            if x == 0:
                x = 1
                now += 2
            # Step 156 of the next pass is done after one more.
            base = now + 1 - 156
