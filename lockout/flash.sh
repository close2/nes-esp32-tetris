#!/bin/sh
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
#
# Writes the lockout chip (U6, ATtiny13A) with an AVR programmer.
#   ./flash.sh usbasp         or any other programmer that avrdude knows;
#   ./flash.sh avrisp -P /dev/ttyUSB0     further options go to avrdude
#
# The fuses come last: they switch the chip to the console's clock, and from
# then on it answers a programmer only while 1 to 4 MHz arrive at its pin 2.
set -eu
cd "$(dirname "$0")"
[ $# -gt 0 ] || { sed -n '5,7p' "$0"; exit 1; }
PROGRAMMER=$1
shift
exec avrdude -p t13a -c "$PROGRAMMER" -B 10 "$@" \
    -U flash:w:avrciczz/avrciczz.hex:i \
    -U eeprom:w:region-ntsc.hex:i \
    -U hfuse:w:0xfb:m \
    -U lfuse:w:0x70:m
