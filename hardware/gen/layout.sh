#!/bin/sh
# Place the parts, draw the tracks and pour ground with pcb-maker
# (https://github.com/floitsch/pcb-maker).
#
# Reads the schematic in ../kicad and design.py, writes the board, its project
# file and its design rules in ../kicad.  Everything in between, with
# pcb-maker's reports, is in ../.cache/layout.
#
# The program is fetched on first use.  Its download page only has the newest
# snapshot: if that is no longer the one this board was made with, build commit
# ebc9c2d747c4 and point PCB_MAKER to the program.
# LAYOUT_THREADS caps the CPU usage (default 4); it does not change the result.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
CACHE="$HERE/../.cache"
KICAD="$HERE/../kicad"
NAME=nes-esp32-tetris
COMMIT=ebc9c2d747c4
SHA256=48d34ab3d23c9652e8cf5b14b2a5443dcbfe19f58164beadac6379691b0783ef
WORK="$CACHE/layout"
mkdir -p "$CACHE"

if [ -z "${PCB_MAKER:-}" ]; then
    DIR="$CACHE/pcb-maker-$COMMIT"
    PCB_MAKER="$DIR/pcb-maker-linux-x86_64/pcb-maker"
    if [ ! -x "$PCB_MAKER" ]; then
        TAR="$CACHE/pcb-maker.tar.gz"
        echo "fetching pcb-maker $COMMIT ..."
        curl -fsSL -o "$TAR" \
            "https://github.com/floitsch/pcb-maker/releases/download/snapshot/pcb-maker-linux-x86_64.tar.gz"
        if ! echo "$SHA256  $TAR" | sha256sum -c - > /dev/null 2>&1; then
            echo "the snapshot of pcb-maker has changed; build commit $COMMIT and set PCB_MAKER" >&2
            exit 1
        fi
        mkdir -p "$DIR"
        tar -xzf "$TAR" -C "$DIR"
    fi
fi

# the bare board, in a copy of the project
rm -rf "$WORK"
mkdir -p "$WORK/bare" "$WORK/project"
for f in "$NAME.kicad_sch" "$NAME.kicad_sym" "$NAME.kicad_pro" sym-lib-table fp-lib-table; do
    cp "$KICAD/$f" "$WORK/bare/"
done
cp -r "$KICAD/$NAME.pretty" "$WORK/bare/"
python3 "$HERE/gen_pcb.py" "$WORK/bare"

BARE="$WORK/bare/$NAME.kicad_pcb"
python3 "$HERE/gen_layout.py" "$WORK/project"
"$PCB_MAKER" import-kicad-netlist "$WORK/bare/$NAME.kicad_sch" "$WORK/project" "$NAME" \
    --footprints-from "$BARE" --mechanical-from "$BARE" --stackup-from "$BARE" \
    > "$WORK/import.json" 2> "$WORK/import.log" \
    || { echo "import failed, see $WORK/import.log" >&2; exit 1; }
RAYON_NUM_THREADS=${LAYOUT_THREADS:-4} "$PCB_MAKER" layout-kicad-board \
    "$WORK/project" "$NAME" "$WORK/out" "$WORK/project/router.json" "$WORK/project/layout.json" \
    > "$WORK/layout.log" 2>&1 \
    || { echo "layout failed, see $WORK/layout.log" >&2; exit 1; }
grep '^verdict:' "$WORK/layout.log" || true

for ext in kicad_pcb kicad_pro kicad_dru; do
    cp "$WORK/out/result/$NAME.$ext" "$KICAD/"
done
