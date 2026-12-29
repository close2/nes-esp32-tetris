#!/bin/sh
# Assembles the loader: build/loader.bin, the 65536 bytes of slots 0 and 1.
# Needs ca65 and ld65 (package cc65).
set -eu
cd "$(dirname "$0")"
mkdir -p build
ca65 -o build/loader.o loader.s
ld65 -C loader.cfg -o build/loader.bin -m build/loader.map build/loader.o
# The stand-in game of the tests.
ca65 -o build/toygame.o sim/toygame.s
ld65 -C sim/toygame.cfg -o build/toygame.bin build/toygame.o
grep -E '^(INIT|STUB|RAMCODE|TAIL[01]) ' build/loader.map
