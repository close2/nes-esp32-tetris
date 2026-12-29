#!/bin/sh
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
#
# Turns mapper.v into the programming files for the ATF1504AS:
#   mapper.jed   the fuse map
#   mapper.svf   the same as steps for a JTAG port
#   mapper.fit   the fitter's report: pins, macrocells, timing
# and tests the fuse map with ./test.sh --gate.
#
# Needs yosys, cargo, iverilog and https://github.com/close2/atf15xx-fitter:
#   ATF15XX_FITTER=/path/to/atf15xx-fitter ./fit.sh
#
# "-preassign keep" makes the fitter fail rather than move a pin: the pins
# are those of the board.
set -eu
cd "$(dirname "$0")"
: "${ATF15XX_FITTER:?set ATF15XX_FITTER to the checkout of close2/atf15xx-fitter}"
python3 check_pins.py
mkdir -p build
sed -n 's|^//PIN: \([a-z0-9_]*\) *: *\([0-9]*\)$|\1 = \2|p' mapper.v > build/mapper.pin

# The fitter has no notion of a register's initial value, and its yosys script
# stops at one.  So they are taken out here.  In the chip the value comes from
# a fuse that also inverts the register's input, so it depends on how the
# fitter built the register: the test below checks that all start at 0.
yosys -q -l build/yosys.log -p "read_verilog mapper.v; hierarchy -auto-top; proc;
    setattr -unset init w:*; script $ATF15XX_FITTER/yosys/synth_atf15xx.ys;
    write_json build/mapper.json"
cargo run --quiet --release --manifest-path "$ATF15XX_FITTER/Cargo.toml" -- \
    -i build/mapper.json -d ATF1504AS -p TQFP44 -tpd 10 --pins build/mapper.pin -preassign keep \
    -o build/mapper.jed --svf build/mapper.svf --report build/mapper.fit > build/fitter.log

./test.sh --gate build/mapper.jed
cp build/mapper.jed build/mapper.svf build/mapper.fit .
grep Macrocells: mapper.fit
