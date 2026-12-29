#!/bin/sh
# Builds the loader and runs it in the model of a console (sim/).
# Needs cc65 and the Python module py65.  Takes a few minutes.
#   ./test.sh            the tests
#   ./test.sh --trace    also writes build/mapper.trace for ../hardware/cpld/test.sh
set -eu
cd "$(dirname "$0")"
./build.sh
if [ "${1:-}" = --trace ]; then
    python3 sim/test_loader.py --trace build/mapper.trace
else
    python3 sim/test_loader.py
fi
