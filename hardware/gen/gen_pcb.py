#!/usr/bin/env python3
"""Build the board from design.py with KiCad's pcbnew module.

    gen_pcb.py place            footprints, outline, keep-outs
    gen_pcb.py finish           pour ground on an already-routed board, save

Run with the system Python that can `import pcbnew`.
"""

import json
import math
import re
import os
import sys

import pcbnew

import design as d
import geometry as g

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "kicad"))
PCB = os.path.join(OUT, d.PROJECT + ".kicad_pcb")
PRO = os.path.join(OUT, d.PROJECT + ".kicad_pro")
OX, OY = 150.0, 130.0        # where the board origin sits on the KiCad page
FP_DIRS = {d.PROJECT: os.path.join(OUT, d.PROJECT + ".pretty")}

mm = pcbnew.FromMM


def P(x, y):
    """Board coordinates (y up) -> KiCad position."""
    return pcbnew.VECTOR2I(mm(OX + x), mm(OY - y))


def to_board(pos):
    return pcbnew.ToMM(pos.x) - OX, OY - pcbnew.ToMM(pos.y)


NETCLASSES = [
    # name, clearance, track, via diameter, via drill, patterns
    ("Power", 0.2, 0.5, 0.8, 0.4, ["GND", "+3V3", "+5V", "VLDO", "PROG_5V"]),
]


def patch_project():
    j = json.load(open(PRO))
    rules = j["board"]["design_settings"]["rules"]
    rules.update({"min_copper_edge_clearance": 0.2, "min_clearance": 0.15,
                  "min_track_width": 0.15, "min_hole_clearance": 0.2,
                  "min_text_height": 0.5, "min_text_thickness": 0.06})
    sev = j["board"]["design_settings"].setdefault("rule_severities", {})
    sev.update({"lib_footprint_mismatch": "ignore", "lib_footprint_issues": "ignore"})
    base = dict(j["net_settings"]["classes"][0])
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
    json.dump(j, open(PRO, "w"), indent=2)


# ------------------------------------------------------------------ helpers ---

class Builder:
    def __init__(self, board):
        self.b = board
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
        path = FP_DIRS.get(lib, "/usr/share/kicad/footprints/%s.pretty" % lib)
        fp = pcbnew.FootprintLoad(path, name)
        if fp is None:
            raise RuntimeError("footprint not found: " + part.fp)
        fp.SetFPID(pcbnew.LIB_ID(lib, name))
        fp.SetReference(part.ref)
        fp.SetValue(part.value)
        fp.SetPosition(P(*part.pos))
        fp.SetOrientationDegrees(part.rot)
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

    def track(self, pts, net, width=0.25, layer=pcbnew.F_Cu, lock=True):
        for a, b_ in zip(pts, pts[1:]):
            t = pcbnew.PCB_TRACK(self.b)
            t.SetStart(P(*a))
            t.SetEnd(P(*b_))
            t.SetWidth(mm(width))
            t.SetLayer(layer)
            t.SetNet(self.net(net))
            t.SetLocked(lock)
            self.b.Add(t)

    def via(self, pos, net, dia=0.6, drill=0.3, lock=True):
        v = pcbnew.PCB_VIA(self.b)
        v.SetPosition(P(*pos))
        v.SetViaType(pcbnew.VIATYPE_THROUGH)
        v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu)
        v.SetDrill(mm(drill))
        v.SetWidth(pcbnew.F_Cu, mm(dia))
        v.SetNet(self.net(net))
        v.SetLocked(lock)
        self.b.Add(v)

    def shape_line(self, a, b_, layer, width=0.1):
        s = pcbnew.PCB_SHAPE(self.b)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(P(*a))
        s.SetEnd(P(*b_))
        s.SetLayer(layer)
        s.SetWidth(mm(width))
        self.b.Add(s)

    def shape_arc(self, a, mid, b_, layer, width=0.1):
        s = pcbnew.PCB_SHAPE(self.b)
        s.SetShape(pcbnew.SHAPE_T_ARC)
        s.SetArcGeometry(P(*a), P(*mid), P(*b_))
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

    def zone(self, pts, layers, net=None, keepout=None, name=""):
        z = pcbnew.ZONE(self.b)
        ls = pcbnew.LSET()
        for layer in layers:
            ls.AddLayer(layer)
        z.SetLayerSet(ls)
        z.SetZoneName(name)
        outline = z.Outline()
        outline.NewOutline()
        for x, y in pts:
            outline.Append(mm(OX + x), mm(OY - y))
        if keepout:
            z.SetIsRuleArea(True)
            z.SetDoNotAllowTracks("tracks" in keepout)
            z.SetDoNotAllowVias("vias" in keepout)
            z.SetDoNotAllowZoneFills("pour" in keepout)
            z.SetDoNotAllowPads(False)
            z.SetDoNotAllowFootprints(False)
        else:
            z.SetNet(self.net(net))
            z.SetMinThickness(mm(0.25))
            z.SetLocalClearance(mm(0.3))
            z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL)
            z.SetThermalReliefGap(mm(0.3))
            z.SetThermalReliefSpokeWidth(mm(0.4))
            z.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS)
        self.b.Add(z)
        return z


def pad_pos(fp, number):
    for pad in fp.Pads():
        if pad.GetNumber() == number:
            return to_board(pad.GetPosition())
    raise KeyError(number)


def circle_pts(cx, cy, r, n=32):
    return [(cx + r * math.cos(2 * math.pi * i / n), cy + r * math.sin(2 * math.pi * i / n))
            for i in range(n)]


def ring_pts(cx, cy, r_in, r_out, a0, a1, step=10):
    """Half-ring as a simple polygon (keep-out areas with holes do not export well)."""
    n = int((a1 - a0) / step)
    angles = [math.radians(a0 + i * step) for i in range(n + 1)]
    outer = [(cx + r_out * math.cos(a), cy + r_out * math.sin(a)) for a in angles]
    inner = [(cx + r_in * math.cos(a), cy + r_in * math.sin(a)) for a in reversed(angles)]
    return outer + inner


# -------------------------------------------------------------------- place ---

def place():
    if os.path.exists(PCB):
        os.replace(PCB, PCB + ".prev")
    board = pcbnew.NewBoard(PCB)
    pcbnew.SaveBoard(PCB, board)
    patch_project()
    board = pcbnew.LoadBoard(PCB)
    ds = board.GetDesignSettings()
    ds.m_CopperEdgeClearance = mm(0.3)
    ds.SetBoardThickness(mm(g.THICKNESS))
    B = Builder(board)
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
    B.zone([(-g.HALF_W, ay), (g.MODULE_CX + g.MODULE_W / 2 + 2.0, ay),
            (g.MODULE_CX + g.MODULE_W / 2 + 2.0, g.HEIGHT), (-g.HALF_W, g.HEIGHT)],
           [pcbnew.F_Cu, pcbnew.B_Cu], keepout=("tracks", "vias", "pour"), name="antenna")
    # no tracks between or beside the gold fingers
    B.zone([(-g.TONGUE_HALF_W, -g.TONGUE_DEPTH), (g.TONGUE_HALF_W, -g.TONGUE_DEPTH),
            (g.TONGUE_HALF_W, -1.0), (-g.TONGUE_HALF_W, -1.0)],
           [pcbnew.F_Cu, pcbnew.B_Cu], keepout=("vias", "pour"), name="card edge")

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

    pcbnew.SaveBoard(PCB, board)
    print("placed %d footprints, %d nets" % (len(fps), board.GetNetCount() - 1))


def finish(board):
    """Ground pours on a routed board.  Can be run again."""
    B = Builder(board)
    have = {z.GetZoneName() for z in board.Zones()}
    pts = [(-g.HALF_W, 0.6), (g.HALF_W, 0.6), (g.HALF_W, g.HEIGHT), (-g.HALF_W, g.HEIGHT)]
    if "GND top" not in have:
        B.zone(pts, [pcbnew.F_Cu], net="GND", name="GND top")
    if "GND bottom" not in have:
        B.zone(pts, [pcbnew.B_Cu], net="GND", name="GND bottom")
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())
    pcbnew.SaveBoard(PCB, board)
    tracks = [t for t in board.GetTracks()]
    vias = sum(1 for t in tracks if t.Type() == pcbnew.PCB_VIA_T)
    print("board saved: %d track segments, %d vias" % (len(tracks) - vias, vias))


def relieve(board, report):
    """Join pads solidly to the pour where the design rule check found a thermal
    relief with too few spokes (tracks beside the pad cut the others off)."""
    text = open(report).read()
    hits = set(re.findall(r"\[starved_thermal\].*?Pad (\S+) \[[^\]]*\] of (\S+)", text, re.S))
    for number, ref in sorted(hits):
        fp = board.FindFootprintByReference(ref)
        for pad in fp.Pads():
            if pad.GetNumber() == number:
                pad.SetLocalZoneConnection(pcbnew.ZONE_CONNECTION_FULL)
        print("solid pour connection: %s pad %s" % (ref, number))
    if hits:
        pcbnew.ZONE_FILLER(board).Fill(board.Zones())
        pcbnew.SaveBoard(PCB, board)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "place"
    if cmd == "place":
        place()
    elif cmd == "finish":
        finish(pcbnew.LoadBoard(PCB))
    elif cmd == "relieve":
        relieve(pcbnew.LoadBoard(PCB), sys.argv[2])
    else:
        sys.exit(__doc__)
