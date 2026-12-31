#!/usr/bin/env python3
"""Write the settings of pcb-maker, which places the parts and draws the tracks.

    gen_layout.py <directory>

constraints.json  parts with a fixed place, areas to keep free, and which
                  capacitor belongs to which pin (from design.py and geometry.py)
router.json       track widths of the supply nets
layout.json       names constraints.json
"""

import json
import os
import sys

import design as d
import geometry as g
from gen_pcb import NETCLASSES, OX, OY

MIN_POWER_TRACK = 0.3    # where a supply track has to squeeze through


def box(x0, x1, y0, y1, copper=False):
    """Keep-out from board coordinates.  pcb-maker measures from the top left corner, y down."""
    out = {"x": [round(g.HALF_W + x0, 2), round(g.HALF_W + x1, 2)],
           "y": [round(g.HEIGHT - y1, 2), round(g.HEIGHT - y0, 2)], "side": "both"}
    if copper:
        out["copper"] = True          # no tracks either; otherwise only no parts
    return out


def constraints():
    antenna = g.MODULE_TOP - g.ANTENNA_H
    keepout = [
        box(-g.HALF_W, g.HALF_W, -g.TONGUE_DEPTH, 1.0),
        box(-g.HALF_W, g.MODULE_CX + g.MODULE_W / 2 + 2.0, antenna, g.HEIGHT),
    ]
    for x, y, r in g.SHELL_PEGS:
        # The margins are those of the layout that was chosen.  The search is
        # that sensitive: 0.05 mm more or less here gives quite another board.
        rx, ry = r + 0.05, r + 0.1
        keepout.append(box(x - rx, x + rx, y - ry, y + ry))
    # No copper around the contacts, where the edge is bevelled.  Without this
    # the router goes there, and KiCad's design rule check does not notice.
    for x0, x1, y0, y1 in g.BEVEL:
        keepout.append(box(x0, x1, y0, y1, copper=True))
    return {
        "version": 1,
        "move_all": True,
        "front": ["*"],
        "place": [{"part": p.ref, "origin": "absolute", "x": round(OX + p.pos[0], 3),
                   "y": round(OY - p.pos[1], 3), "angle": p.rot}
                  for p in d.PARTS if p.pos],
        "keepout": keepout,
        # advisory: as near as the other parts allow
        "near": [{"part": p.ref, "pin_of": p.near[0], "max_mm": p.near[1], "advisory": True}
                 for p in d.PARTS if p.near],
    }


def router():
    return {"net_classes": [
        {"name": name, "nets": nets, "track_width_mm": track, "clearance_mm": clearance,
         "via_diameter_mm": via, "via_drill_mm": drill, "min_track_width_mm": MIN_POWER_TRACK}
        for name, clearance, track, via, drill, nets in NETCLASSES]}


def main(out):
    for name, content in (("constraints", constraints()), ("router", router()),
                          ("layout", {"placer": {"constraints": "constraints.json"}})):
        with open(os.path.join(out, name + ".json"), "w") as f:
            json.dump(content, f, indent=1)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
