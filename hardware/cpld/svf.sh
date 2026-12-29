#!/bin/sh
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
#
# Turns mapper.jed into mapper.svf, the file a JTAG adapter plays into the
# chip (erase, program, read back and compare).  Then turns the result back into a
# fuse map and compares it with mapper.jed.
#
# Needs https://github.com/whitequark/prjbureau and the Python module bitarray:
#   PRJBUREAU=/path/to/prjbureau ./svf.sh
set -eu
cd "$(dirname "$0")"
: "${PRJBUREAU:?set PRJBUREAU to the checkout of whitequark/prjbureau}"
mkdir -p build
conv() { (cd "$PRJBUREAU" && python3 -m util.fuseconv -d ATF1504AS "$1" "$2"); }
HERE=$(pwd)
conv "$HERE/mapper.jed" "$HERE/build/mapper.svf"
conv "$HERE/build/mapper.svf" "$HERE/build/back.jed"
conv "$HERE/build/back.jed" "$HERE/build/back.svf"
# The first file starts with the title and date of the fuse map.
grep -v '^// \(JEDEC file for\|Created on\)' build/mapper.svf > build/a.svf
cmp build/a.svf build/back.svf
{ echo "// Mapper of the NES ESP32 Tetris cartridge, for the ATF1504AS-10AU44"; cat build/a.svf; } > mapper.svf
echo "mapper.svf: $(wc -l < mapper.svf) lines, converts back to the same fuses"
