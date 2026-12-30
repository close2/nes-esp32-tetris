#!/usr/bin/env python3
"""Write the project footprint library (nes-esp32-tetris.pretty)."""

import math
import os

import design as d
import geometry as g
from sexp import S, Sym, dump, find, first, parse

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "kicad")
PRETTY = os.path.join(OUT, d.PROJECT + ".pretty")
KICAD_FP = "/usr/share/kicad/footprints/"


def stroke(w):
    return S("stroke", S("width", w), S("type", Sym("solid")))


def line(x1, y1, x2, y2, layer, w=0.1):
    return S("fp_line", S("start", x1, y1), S("end", x2, y2), stroke(w), S("layer", layer))


def rect(x1, y1, x2, y2, layer, w=0.05):
    return S("fp_rect", S("start", x1, y1), S("end", x2, y2), stroke(w),
             S("fill", Sym("no")), S("layer", layer))


def circle(cx, cy, r, layer, w=0.1):
    return S("fp_circle", S("center", cx, cy), S("end", cx + r, cy), stroke(w),
             S("fill", Sym("no")), S("layer", layer))


def arc(sx, sy, mx, my, ex, ey, layer, w=0.1):
    return S("fp_arc", S("start", sx, sy), S("mid", mx, my), S("end", ex, ey), stroke(w),
             S("layer", layer))


def text(kind, txt, x, y, layer, size=1.0, hide=False):
    eff = S("effects", S("font", S("size", size, size), S("thickness", size * 0.15)))
    if kind in ("Reference", "Value"):
        node = S("property", kind, txt, S("at", x, y, 0), S("layer", layer))
        if hide:
            node.append(S("hide", Sym("yes")))
        node.append(eff)
        return node
    return S("fp_text", Sym("user"), txt, S("at", x, y, 0), S("layer", layer), eff)


def smd(num, x, y, w, h, layers=("F.Cu", "F.Mask", "F.Paste"), shape="roundrect"):
    p = S("pad", num, Sym("smd"), Sym(shape), S("at", x, y), S("size", w, h),
          S("layers", *layers))
    if shape == "roundrect":
        p.append(S("roundrect_rratio", 0.15))
    return p


def footprint(name, descr, items, attr="smd"):
    return S("footprint", name, S("version", 20240108), S("generator", "nes_esp32_tetris_gen"),
             S("layer", "F.Cu"), S("descr", descr), S("attr", Sym(attr)), *items)


def card_edge():
    """The 72 gold fingers.  Footprint origin: middle of the tongue base, y down."""
    items = [text("Reference", "REF**", 0, -1.2, "F.Fab", 1.0),
             text("Value", "NES_CardEdge_72", 0, 1.0, "F.Fab", 1.0, hide=True)]
    for n in range(1, 73):
        layers = ("F.Cu", "F.Mask") if n <= 36 else ("B.Cu", "B.Mask")
        items.append(S("pad", str(n), Sym("connect"), Sym("rect"), S("at", g.pad_x(n), -g.PAD_Y),
                       S("size", g.pad_w(n), g.PAD_H), S("layers", *layers)))
    w, dep = g.TONGUE_HALF_W, g.TONGUE_DEPTH
    for layer in ("F.Fab", "B.Fab"):
        items.append(rect(-w, 0, w, dep, layer, 0.1))
    items.append(text("user", "1", g.pad_x(1), -1.0, "F.SilkS", 1.0))
    items.append(text("user", "36", g.pad_x(36), -1.0, "F.SilkS", 1.0))
    return footprint("NES_CardEdge_72",
                     "NES cartridge edge: 72 contacts at 2.5 mm pitch, 1 to 36 on the front "
                     "(pad 1 on the right), 37 to 72 on the back. Dimensions from the NESdev wiki.",
                     items, attr="exclude_from_pos_files")


def esp32_tight():
    src = parse(open(KICAD_FP + "RF_Module.pretty/ESP32-WROOM-32E.kicad_mod").read())
    xs, ys = [], []
    keep = []
    for item in src:
        if isinstance(item, list) and first(item, "layer") is not None:
            layer = first(item, "layer")[1]
            if item[0].startswith("fp_") and layer == "F.CrtYd":
                continue
        if isinstance(item, list) and item[0] == "zone":
            continue          # the library's 48 x 41 mm antenna keep-out; the board has its own
        # The outline of the module: it reaches past the pads, at the antenna.
        if isinstance(item, list) and item[0] in ("fp_line", "fp_rect") and first(item, "layer")[1] == "F.Fab":
            for key in ("start", "end"):
                p = first(item, key)
                xs.append(float(p[1]))
                ys.append(float(p[2]))
        keep.append(item)
    for p in find(src, "pad"):
        drill = first(p, "drill")
        if drill is not None and float(drill[1]) < 0.3:
            drill[1] = 0.3    # ground vias in the centre pad: 0.2 mm is below the cheap fab limit
        at, size = first(p, "at"), first(p, "size")
        xs += [float(at[1]) - float(size[1]) / 2, float(at[1]) + float(size[1]) / 2]
        ys += [float(at[2]) - float(size[2]) / 2, float(at[2]) + float(size[2]) / 2]
    keep[1] = "ESP32-WROOM-32E_TightCourtyard"
    keep.append(rect(min(xs) - 0.25, min(ys) - 0.25, max(xs) + 0.25, max(ys) + 0.25, "F.CrtYd"))
    return keep, (min(xs), min(ys), max(xs), max(ys))


def main():
    os.makedirs(PRETTY, exist_ok=True)
    fps = [card_edge(), esp32_tight()[0]]
    for fp in fps:
        with open(os.path.join(PRETTY, fp[1] + ".kicad_mod"), "w") as f:
            f.write(dump(fp) + "\n")
    with open(os.path.join(OUT, "fp-lib-table"), "w") as f:
        f.write('(fp_lib_table\n\t(version 7)\n\t(lib (name "%s")(type "KiCad")'
                '(uri "${KIPRJMOD}/%s.pretty")(options "")(descr "Project footprints"))\n)\n'
                % (d.PROJECT, d.PROJECT))
    print("footprints:", ", ".join(fp[1] for fp in fps))


if __name__ == "__main__":
    main()
