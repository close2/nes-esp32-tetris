#!/bin/sh
# Tests the mapper.  Needs iverilog.
#   ./test.sh [--gate] [TRACE]
#
# Without TRACE: the directed tests.  With TRACE: the replay of a trace that
# ../../loader/test.sh --trace wrote (../../loader/build/mapper.trace).
# --gate tests the fitter's model of the programmed chip (build/mapper.vo,
# made by ./fit.sh) in place of mapper.v.
set -eu
cd "$(dirname "$0")"
mkdir -p build
SOURCES=mapper.v
FLAGS=
if [ "${1:-}" = --gate ]; then
    shift
    # The model needs two repairs before a simulator accepts it.
    sed -f gate_fix.sed build/mapper.vo > build/mapper_gate.v
    SOURCES="gate_prims.v build/mapper_gate.v"
    FLAGS=-DGATE
else
    python3 check_pins.py
fi
iverilog -g2012 $FLAGS -o build/mapper_tb.vvp mapper_tb.v $SOURCES
vvp build/mapper_tb.vvp ${1:++trace=$1} | tee build/mapper_tb.out
tail -2 build/mapper_tb.out | grep -q '^ok$'
