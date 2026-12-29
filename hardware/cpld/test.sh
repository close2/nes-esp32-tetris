#!/bin/sh
# Tests mapper.v.  Needs iverilog.
#   ./test.sh            the directed tests
#   ./test.sh TRACE      also replays a trace written by ../../loader/test.sh
set -eu
cd "$(dirname "$0")"
mkdir -p ../.cache
python3 check_pins.py
iverilog -g2012 -o ../.cache/mapper_tb.vvp mapper_tb.v mapper.v
vvp ../.cache/mapper_tb.vvp ${1:++trace=$1} | tee ../.cache/mapper_tb.out
tail -2 ../.cache/mapper_tb.out | grep -q '^ok$'
