#!/usr/bin/env python3
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""Compares the ports of mapper.v with the pins of U5 in ../gen/design.py."""

import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "gen"))
import design

SKIP = {"JTAG_TDI", "JTAG_TMS", "JTAG_TCK", "JTAG_TDO5", "+5V", "GND"}
board = {net.lower(): pin for pin, net in design.CPLD_PINS.items() if net not in SKIP}
text = open(os.path.join(HERE, "mapper.v")).read()
ports = text[text.index("module mapper"):text.index(");")]
logic = set(re.findall(r"(?:input|output|inout)\s+wire\s+(\w+)", ports))
problems = ["on the board but not in mapper.v: " + n for n in sorted(set(board) - logic)]
problems += ["in mapper.v but not on the board: " + n for n in sorted(logic - set(board))]
for p in problems:
    print(p)
if problems:
    sys.exit(1)
numbers = {name: number for number, name in design.CPLD_IO.items()}
want = {name: numbers[pin] for name, pin in board.items()}
# The fitter reads the pin numbers from the "//PIN:" lines at the end of mapper.v.
have = {m[0]: int(m[1]) for m in re.findall(r"^//PIN: (\w+)\s*: (\d+)", text, re.M)}
if have != want:
    if "--write" not in sys.argv:
        print('the "//PIN:" lines of mapper.v differ from the board; run check_pins.py --write')
        sys.exit(1)
    lines = ['//PIN: CHIP "mapper" ASSIGNED TO AN TQFP44']
    lines += ["//PIN: %-10s : %d" % (n, want[n]) for n in sorted(want, key=want.get)]
    head = text[:text.index("// Pin assignment")] if "// Pin assignment" in text else text.rstrip("\n") + "\n\n"
    open(os.path.join(HERE, "mapper.v"), "w").write(
        head + "// Pin assignment, written by check_pins.py from ../gen/design.py.\n//\n"
        + "\n".join(lines) + "\n")
    print("pin lines written")
print("%d signals and their pins agree with the board" % len(logic))
