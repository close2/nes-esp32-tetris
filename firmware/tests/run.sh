#!/bin/sh
# Runs the tests on this computer. They need no hardware.
#   TOIT=/path/to/toit tests/run.sh
set -eu
cd "$(dirname "$0")"
for t in *-test.toit; do
    printf '%s: ' "$t"
    case $t in
        jtag-test.toit) "${TOIT:-toit}" run "$t" ../../hardware/cpld/mapper.svf ;;
        *) "${TOIT:-toit}" run "$t" ;;
    esac
done
