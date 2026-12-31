#!/usr/bin/env python3
"""Check on the finished board what KiCad's design rule check does not.

* every pad is on the net that design.py gives it
* the parts with a fixed place are there
* no track, via or pour where the edge around the contacts is bevelled
"""

import os
import sys

import pcbnew

import design as d
import geometry as g
from gen_pcb import P, to_board

HERE = os.path.dirname(os.path.abspath(__file__))
PCB = os.path.join(HERE, "..", "kicad", d.PROJECT + ".kicad_pcb")


def nets(board):
    want = {(p.ref, pin): net for p in d.PARTS for pin, net in p.pins.items() if net}
    got = {}
    for fp in board.GetFootprints():
        for pad in fp.Pads():
            net = pad.GetNetname().lstrip("/")
            if pad.GetNumber() and net and not net.startswith("unconnected-"):
                key = (fp.GetReference(), pad.GetNumber())
                if got.setdefault(key, net) != net:
                    yield "%s pad %s is on %s and %s" % (key + (got[key], net))
    for key in sorted(set(want) | set(got)):
        if want.get(key) != got.get(key):
            yield "%s pad %s is on %s, design.py says %s" % (key + (got.get(key), want.get(key)))


def places(board):
    for p in d.PARTS:
        fp = board.FindFootprintByReference(p.ref)
        if fp is None:
            yield "%s is missing" % p.ref
        elif p.pos:
            x, y = to_board(fp.GetPosition())
            turn = (fp.GetOrientationDegrees() - p.rot) % 360
            if max(abs(x - p.pos[0]), abs(y - p.pos[1])) > 0.01 or min(turn, 360 - turn) > 0.1:
                yield "%s is at %.2f, %.2f and not at its place" % (p.ref, x, y)


def bevel(board):
    layers = (pcbnew.F_Cu, pcbnew.B_Cu)
    for x0, x1, y0, y1 in g.BEVEL:
        area = pcbnew.SHAPE_POLY_SET()
        area.NewOutline()
        for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
            area.Append(P(x, y))
        for item in list(board.GetTracks()) + [z for z in board.Zones() if not z.GetIsRuleArea()]:
            for layer in layers:
                if not item.IsOnLayer(layer):
                    continue
                if isinstance(item, pcbnew.ZONE):
                    copper = pcbnew.SHAPE_POLY_SET(item.GetFilledPolysList(layer))
                else:
                    copper = pcbnew.SHAPE_POLY_SET()
                    item.TransformShapeToPolygon(copper, layer, 0, pcbnew.FromMM(0.01),
                                                 pcbnew.ERROR_OUTSIDE)
                copper.BooleanIntersection(area)
                if copper.OutlineCount():
                    yield "%s on %s runs where the contacts are bevelled" % (
                        item.GetNetname(), board.GetLayerName(layer))


def main():
    board = pcbnew.LoadBoard(sys.argv[1] if len(sys.argv) > 1 else PCB)
    bad = sorted(set(nets(board)) | set(places(board)) | set(bevel(board)))
    for line in bad:
        print("ERROR", line)
    print("nets, fixed parts and bevel: %d errors" % len(bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
