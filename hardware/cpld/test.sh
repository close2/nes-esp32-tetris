#!/bin/sh
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
#
# Tests the mapper.  Needs iverilog.
#   ./test.sh [--gate FUSES.jed] [TRACE]
#
# Without TRACE: the directed tests.  With TRACE: the replay of a trace that
# ../../loader/test.sh --trace wrote (../../loader/build/mapper.trace).
# --gate tests the chip as the fuse map makes it (see jed2v.py, which needs
# ATF15XX_FITTER) in place of mapper.v.
set -eu
cd "$(dirname "$0")"
mkdir -p build
SOURCE=mapper.v
if [ "${1:-}" = --gate ]; then
    python3 jed2v.py "$2" > build/mapper_gate.v
    SOURCE=build/mapper_gate.v
    shift 2
else
    python3 check_pins.py
fi
iverilog -g2012 -o build/mapper_tb.vvp mapper_tb.v $SOURCE
vvp -n build/mapper_tb.vvp ${1:++trace=$1} | tee build/mapper_tb.out
grep -q '^ok$' build/mapper_tb.out
