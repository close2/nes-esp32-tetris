#!/bin/sh
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
#
# Assembles the program and compares it with the published binary, then lets
# that binary answer a model of the console's lockout chip. Takes two minutes.
#
# The first part needs avra (https://github.com/Ro5bert/avra) and is left out
# without it. AVRA_INCLUDE is the folder with tn13def.inc, if avra does not
# find it by itself.
set -eu
cd "$(dirname "$0")"
if command -v avra > /dev/null; then
    mkdir -p build
    cp avrciczz/avrciczz.asm build/
    (cd build && avra ${AVRA_INCLUDE:+-I "$AVRA_INCLUDE"} -o built.hex avrciczz.asm > avra.log 2>&1) \
        || { cat build/avra.log; exit 1; }
    python3 - <<'P'
import sys
sys.path.insert(0, "sim")
from avr import load_hex
if load_hex("build/built.hex") != load_hex("avrciczz/avrciczz.hex"):
    sys.exit("the source does not give the published binary")
print("the source gives the published binary")
P
else
    echo "avra is not installed: the source is not compared with the binary"
fi
python3 sim/test_lockout.py avrciczz/avrciczz.hex region-ntsc.hex
