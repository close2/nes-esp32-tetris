#!/bin/sh
# Regenerate everything in this folder from gen/geometry.py and gen/design.py.
#
#   ./build.sh            schematic, board (placed and routed), BOM
#   ./build.sh sch        schematic and symbol library only
#   ./build.sh pcb        footprints, placement, tracks, checks
#   ./build.sh bom        bill of materials
#
# Needs KiCad 10 (kicad-cli and its Python module).
# pcb-maker places the parts and draws the tracks, see gen/layout.sh.  It takes about
# ten minutes and overwrites anything done by hand in kicad/nes-esp32-tetris.kicad_pcb.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
GEN="$HERE/gen"
KICAD="$HERE/kicad"
CACHE="$HERE/.cache"
NAME=nes-esp32-tetris
WHAT=${1:-all}
mkdir -p "$CACHE"
cd "$GEN"

want() { [ "$WHAT" = all ] || [ "$WHAT" = "$1" ]; }

# Print a KiCad ERC/DRC report as "count [kind]" and fail on any error.
summarise() {
    grep '^\[' "$1" | sed 's/\]:.*/]/' | sort | uniq -c || true
    if grep -q '; error' "$1"; then
        echo "errors in $1" >&2
        exit 1
    fi
}

if want sch; then
    echo "== schematic"
    python3 design.py
    python3 gen_sch.py
    kicad-cli sch export netlist --format kicadsexpr -o "$CACHE/$NAME.net" \
        "$KICAD/$NAME.kicad_sch" > /dev/null
    python3 check_netlist.py "$CACHE/$NAME.net"
    kicad-cli sch erc --severity-all --format report -o "$CACHE/erc.rpt" \
        "$KICAD/$NAME.kicad_sch" > /dev/null
    summarise "$CACHE/erc.rpt"
    kicad-cli sch export pdf -o "$HERE/$NAME-schematic.pdf" "$KICAD/$NAME.kicad_sch" > /dev/null
fi

if want pcb; then
    echo "== board"
    python3 gen_lib.py
    ./layout.sh
    kicad-cli pcb drc --severity-all --schematic-parity --format report -o "$CACHE/drc.rpt" \
        "$KICAD/$NAME.kicad_pcb" > /dev/null
    summarise "$CACHE/drc.rpt"
    if grep -q '^\[unconnected_items\]' "$CACHE/drc.rpt"; then
        echo "connections are left open, see $CACHE/drc.rpt" >&2
        exit 1
    fi
    python3 check_board.py
fi

if want bom; then
    echo "== bill of materials"
    python3 gen_bom.py
fi

echo "done"
