#!/bin/sh
# Turns mapper.v into mapper.jed for the ATF1504AS.  NOT RUN YET.
#
# Needs yosys, wine and https://github.com/hoglet67/atf15xx_yosys with the
# Atmel fitter in its vendor/ folder (its README says where that comes from):
#   ATF15XX_YOSYS=/path/to/atf15xx_yosys ./fit.sh
#
# Read build/mapper.fit afterwards: it must show every pin where the
# "//PIN:" lines of mapper.v put it.
set -eu
cd "$(dirname "$0")"
: "${ATF15XX_YOSYS:?set ATF15XX_YOSYS to the checkout of hoglet67/atf15xx_yosys}"
mkdir -p build
cp mapper.v build/
cd build
"$ATF15XX_YOSYS/run_yosys.sh" mapper
"$ATF15XX_YOSYS/run_fitter.sh" -d ATF1504AS -p TQFP44 -s 10 mapper
