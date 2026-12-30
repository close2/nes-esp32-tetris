#!/bin/sh
# Autoroute the placed board with fastroute's KiCad plugin and pour ground.
#   route.sh [passes]
# Fetches the fastroute KiCad plugin zip (https://github.com/parisxmas/fastroute)
# into hardware/.cache on first use; set FASTROUTE_PLUGIN to an extracted plugins/
# directory or FASTROUTE_BIN to a custom binary to override.
# FASTROUTE_THREADS caps CPU/RAM usage (default 4).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
CACHE="$HERE/../.cache"
PCB="$HERE/../kicad/nes-esp32-tetris.kicad_pcb"
VER=0.2.0
SHA256=2244ac8277b5d0f1090e0f81b8559ec28778676cd5f025ea8e949b8dfc765a31
PLUGIN=${FASTROUTE_PLUGIN:-$CACHE/fastroute-$VER/plugins}
PASSES=${1:-0}
THREADS=${FASTROUTE_THREADS:-4}
mkdir -p "$CACHE"
if [ ! -f "$PLUGIN/route_cli.py" ]; then
    ZIP="$CACHE/fastroute-kicad-$VER.zip"
    echo "fetching fastroute $VER ..."
    curl -fsSL -o "$ZIP" \
        "https://github.com/parisxmas/fastroute/releases/download/v$VER/fastroute-kicad-$VER.zip"
    # It brings programs that run here: take only the ones that were looked at.
    echo "$SHA256  $ZIP" | sha256sum -c - > /dev/null || { echo "$ZIP is not the expected file" >&2; exit 1; }
    rm -rf "$CACHE/fastroute-$VER"
    python3 -c '
import os, sys, zipfile
zip_path, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(zip_path) as zf:
    zf.extractall(dst)
for root, _, files in os.walk(os.path.join(dst, "plugins", "bin")):
    for name in files:
        p = os.path.join(root, name)
        os.chmod(p, os.stat(p).st_mode | 0o111)
' "$ZIP" "$CACHE/fastroute-$VER"
fi
python3 "$PLUGIN/route_cli.py" "$PCB" \
    --max-passes "$PASSES" --threads "$THREADS" \
    --work-dir "$CACHE/fastroute-work" \
    -- --router.autorouter.max_threads="$THREADS" \
    > "$CACHE/fastroute.log" 2>&1 \
    || { echo "autorouter failed, see $CACHE/fastroute.log" >&2; exit 1; }
python3 "$HERE/gen_pcb.py" finish
