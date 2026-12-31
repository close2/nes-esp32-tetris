#!/usr/bin/env python3
"""Build the bare board from design.py with KiCad's pcbnew module.

    gen_pcb.py <directory>      footprints, outline, labels and keep-outs

The directory is a copy of the KiCad project.  Only the parts with a fixed
place are where they belong, the others lie in a heap; layout.sh has
pcb-maker place them and draw the tracks.

Run with the system Python that can `import pcbnew`.
"""

import json
import os
import sys

import pcbnew

import design as d
import geometry as g

OX, OY = 150.0, 130.0        # where the board origin sits on the KiCad page
HEAP = (0.0, 30.0)           # where the parts without a fixed place start

mm = pcbnew.FromMM


def P(x, y):
    """Board coordinates (y up) -> KiCad position."""
    return pcbnew.VECTOR2I(mm(OX + x), mm(OY - y))


def to_board(pos):
    return pcbnew.ToMM(pos.x) - OX, OY - pcbnew.ToMM(pos.y)


NETCLASSES = [
    # name, clearance, track, via diameter, via drill, patterns
    ("Power", 0.2, 0.5, 0.8, 0.4, ["GND", "+3V3", "+5V", "/VLDO", "/PROG_5V"]),
]


def patch_project(pro):
    j = json.load(open(pro))
    rules = j["board"]["design_settings"]["rules"]
    rules.update({"min_copper_edge_clearance": 0.2, "min_clearance": 0.15,
                  "min_track_width": 0.15, "min_hole_clearance": 0.2,
                  "min_text_height": 0.5, "min_text_thickness": 0.06})
    sev = j["board"]["design_settings"].setdefault("rule_severities", {})
    sev.update({"lib_footprint_mismatch": "ignore", "lib_footprint_issues": "ignore"})
    base = dict([c for c in j["net_settings"]["classes"] if c["name"] == "Default"][0])
    base.update({"clearance": 0.2, "track_width": 0.2, "via_diameter": 0.6, "via_drill": 0.3})
    classes = [base]
    patterns = []
    for name, clr, track, vd, vdrill, pats in NETCLASSES:
        c = dict(base)
        c.update({"name": name, "clearance": clr, "track_width": track,
                  "via_diameter": vd, "via_drill": vdrill, "priority": len(classes) - 1})
        classes.append(c)
        patterns += [{"netclass": name, "pattern": p} for p in pats]
    j["net_settings"]["classes"] = classes
    j["net_settings"]["netclass_patterns"] = patterns
    j["board"]["design_settings"]["defaults"] = j["board"]["design_settings"].get("defaults", {})
    with open(pro, "w") as f:
        json.dump(j, f, indent=2)


# ------------------------------------------------------------------ helpers ---

class Builder:
    def __init__(self, board, out):
        self.b = board
        self.out = out
        self.nets = {}

    def net(self, name):
        if name not in self.nets:
            ni = self.b.FindNet(name)
            if ni is None:
                ni = pcbnew.NETINFO_ITEM(self.b, name)
                self.b.Add(ni)
            self.nets[name] = ni
        return self.nets[name]

    def footprint(self, part):
        lib, name = part.fp.split(":")
        path = os.path.join(self.out if lib == d.PROJECT else "/usr/share/kicad/footprints",
                            lib + ".pretty")
        fp = pcbnew.FootprintLoad(path, name)
        if fp is None:
            raise RuntimeError("footprint not found: " + part.fp)
        fp.SetFPID(pcbnew.LIB_ID(lib, name))
        fp.SetReference(part.ref)
        fp.SetValue(part.value)
        fp.SetPosition(P(*(part.pos or HEAP)))
        fp.SetOrientationDegrees(part.rot)
        fp.SetLocked(part.pos is not None)       # pcb-maker leaves locked parts alone
        fp.SetPath(pcbnew.KIID_PATH("/" + part.uuid))
        fp.SetSheetname("/")
        fp.SetSheetfile(d.PROJECT + ".kicad_sch")
        for key, val in (("MPN", part.mpn), ("Source", part.src), ("Description", part.note)):
            if val:
                fp.SetField(key, val)
                f = fp.GetField(key)
                if f is not None:
                    f.SetVisible(False)
        if part.dnp:
            fp.SetDNP(True)
        if part.ref[0] not in "U":
            # dense board: these designators go on the assembly (Fab) layer only
            r = fp.Reference()
            r.SetLayer(pcbnew.F_Fab)
            r.SetPosition(fp.GetPosition())
            r.SetTextSize(pcbnew.VECTOR2I(mm(0.6), mm(0.6)))
            r.SetTextThickness(mm(0.09))
        for pad in fp.Pads():
            netname = part.pins.get(pad.GetNumber())
            if netname:
                pad.SetNet(self.net(netname))
                if pad.GetAttribute() == pcbnew.PAD_ATTRIB_PTH:
                    # header pins: solid into the pour, a thermal relief can be cut off here
                    pad.SetLocalZoneConnection(pcbnew.ZONE_CONNECTION_FULL)
        self.b.Add(fp)
        return fp

    def shape_line(self, a, b_, layer, width=0.1):
        s = pcbnew.PCB_SHAPE(self.b)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(P(*a))
        s.SetEnd(P(*b_))
        s.SetLayer(layer)
        s.SetWidth(mm(width))
        self.b.Add(s)

    def text(self, txt, pos, layer=pcbnew.F_SilkS, size=1.0, bold=False):
        t = pcbnew.PCB_TEXT(self.b)
        t.SetText(txt)
        t.SetPosition(P(*pos))
        t.SetLayer(layer)
        t.SetTextSize(pcbnew.VECTOR2I(mm(size), mm(size)))
        t.SetTextThickness(mm(size * (0.2 if bold else 0.15)))
        t.SetHorizJustify(pcbnew.GR_TEXT_H_ALIGN_CENTER)
        self.b.Add(t)

    def keepout(self, pts, name, tracks):
        """No vias and no pour here, on both sides, and no tracks if so wanted."""
        z = pcbnew.ZONE(self.b)
        ls = pcbnew.LSET()
        ls.AddLayer(pcbnew.F_Cu)
        ls.AddLayer(pcbnew.B_Cu)
        z.SetLayerSet(ls)
        z.SetZoneName(name)
        outline = z.Outline()
        outline.NewOutline()
        for x, y in pts:
            outline.Append(P(x, y))
        z.SetIsRuleArea(True)
        z.SetDoNotAllowTracks(tracks)
        z.SetDoNotAllowVias(True)
        z.SetDoNotAllowZoneFills(True)
        z.SetDoNotAllowPads(False)
        z.SetDoNotAllowFootprints(False)
        self.b.Add(z)


# -------------------------------------------------------------------- place ---

def place(out):
    pcb = os.path.join(out, d.PROJECT + ".kicad_pcb")
    board = pcbnew.NewBoard(pcb)
    pcbnew.SaveBoard(pcb, board)
    patch_project(os.path.join(out, d.PROJECT + ".kicad_pro"))
    board = pcbnew.LoadBoard(pcb)
    ds = board.GetDesignSettings()
    ds.SetBoardThickness(mm(g.THICKNESS))
    B = Builder(board, out)
    fps = {p.ref: B.footprint(p) for p in d.PARTS}

    E = pcbnew.Edge_Cuts
    pts = g.OUTLINE + g.OUTLINE[:1]
    for a, b_ in zip(pts, pts[1:]):
        B.shape_line(a, b_, E)
    for x, y, dia in g.HOLES:
        s = pcbnew.PCB_SHAPE(board)
        s.SetShape(pcbnew.SHAPE_T_CIRCLE)
        s.SetCenter(P(x, y))
        s.SetEnd(P(x + dia / 2, y))
        s.SetLayer(E)
        s.SetWidth(mm(0.1))
        board.Add(s)
    # the pegs of the shell, as a reminder on the drawing layer
    for x, y, r in g.SHELL_PEGS:
        s = pcbnew.PCB_SHAPE(board)
        s.SetShape(pcbnew.SHAPE_T_CIRCLE)
        s.SetCenter(P(x, y))
        s.SetEnd(P(x + r, y))
        s.SetLayer(pcbnew.Cmts_User)
        s.SetWidth(mm(0.1))
        board.Add(s)

    # nothing but glass-fibre under the antenna
    ay = g.MODULE_TOP - g.ANTENNA_H
    B.keepout([(-g.HALF_W, ay), (g.MODULE_CX + g.MODULE_W / 2 + 2.0, ay),
               (g.MODULE_CX + g.MODULE_W / 2 + 2.0, g.HEIGHT), (-g.HALF_W, g.HEIGHT)],
              "antenna", tracks=True)
    # between the gold fingers only tracks; gen_layout.py keeps those off the bevel
    B.keepout([(-g.TONGUE_HALF_W, -g.TONGUE_DEPTH), (g.TONGUE_HALF_W, -g.TONGUE_DEPTH),
               (g.TONGUE_HALF_W, -1.0), (-g.TONGUE_HALF_W, -1.0)],
              "card edge", tracks=False)

    # silkscreen
    B.text("%s rev %s" % (d.PROJECT, d.REV), (34, 30.4), size=1.5, bold=True)
    B.text("1.2 mm, ENIG, bevelled edge", (33, 28.2), size=1.0)
    B.text("JP1: bench only", (23.2, 53.0), size=0.8)
    for ref, labels in (("J2", ["G", "5V", "EN", "0", "TX", "RX"]),
                        ("J3", ["G", "5V", "CK", "DO", "MS", "DI"]),
                        ("J4", ["G", "3V", "CL", "DA"])):
        x0, y0 = [p for p in d.PARTS if p.ref == ref][0].pos
        for i, lab in enumerate(labels):
            B.text(lab, (x0 + i * 2.54, y0 - 3.2), size=0.8)

    pcbnew.SaveBoard(pcb, board)
    print("%d footprints, %d of them with a fixed place, %d nets"
          % (len(fps), sum(1 for p in d.PARTS if p.pos), board.GetNetCount() - 1))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    place(sys.argv[1])
