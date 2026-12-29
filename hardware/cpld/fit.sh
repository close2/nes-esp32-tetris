#!/bin/sh
# Turns mapper.v into the programming file for the ATF1504AS:
#   mapper.jed       the fuse map
#   mapper.fit       the fitter's report: pins, macrocells, equations
#   build/mapper.vo  the fitter's model of the programmed chip, for ./test.sh --gate
#
# Needs yosys, wine and https://github.com/hoglet67/atf15xx_yosys with the
# Atmel fitter in its vendor/ folder (its README says where that comes from):
#   ATF15XX_YOSYS=/path/to/atf15xx_yosys ./fit.sh
#
# "-preassign keep" makes the fitter fail rather than move a pin: the pins
# are those of the board.
set -eu
cd "$(dirname "$0")"
: "${ATF15XX_YOSYS:?set ATF15XX_YOSYS to the checkout of hoglet67/atf15xx_yosys}"
python3 check_pins.py
mkdir -p build
cp mapper.v build/
cd build
"$ATF15XX_YOSYS/run_yosys.sh" mapper > yosys.log 2>&1 || { tail -20 yosys.log; exit 1; }
"$ATF15XX_YOSYS/run_fitter.sh" -d ATF1504AS -p TQFP44 -s 10 mapper \
    -preassign keep -strategy Verilog_sim Verilog
grep -q 'TQFP44 fits' mapper.fit
cp mapper.jed ..
# The report names the folder it was made in.
grep -v '^-lib ' mapper.fit > ../mapper.fit
