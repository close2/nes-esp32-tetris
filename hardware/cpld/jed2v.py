#!/usr/bin/env python3
# Copyright 2026 Christian Loitsch
# SPDX-License-Identifier: Apache-2.0
"""Turns a fuse map of the ATF1504AS back into a Verilog model of the chip.

    ATF15XX_FITTER=/path/to/atf15xx-fitter ./jed2v.py mapper.jed > build/mapper_gate.v

This is the check on the fitter: the model knows nothing of mapper.v or of
what the fitter meant to do, only the fuses.  It includes the value each
flip-flop has after power-on, which is a fuse too.

What each fuse does comes from Project Bureau (github.com/whitequark/prjbureau,
0BSD), whose database the fitter carries: the fuse numbers from there, the
routing from docs/options/logic.rst and notes/xor.txt.

The module has the port names of mapper.v.  Its delays are rough: 10 ns from
pin to pin and 5 ns from clock to pin.
"""

import gzip
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUTPUT, ARRAY, CLOCK_TO_Q, FOLDBACK = 2, 8, 3, 4     # ns


def read_fuses(path):
    text = open(path, encoding="latin-1").read()
    count = int(re.search(r"\bQF(\d+)\*", text)[1])
    default = int(re.search(r"\bF([01])\*", text)[1])
    fuses = [default] * count
    for at, bits in re.findall(r"^L(\d+)\s+([01\s]+)\*", text, re.M):
        for i, bit in enumerate("".join(bits.split())):
            fuses[int(at) + i] = int(bit)
    return fuses


def main():
    fitter = os.environ.get("ATF15XX_FITTER") or sys.exit("set ATF15XX_FITTER to the checkout of atf15xx-fitter")
    chip = json.load(gzip.open(os.path.join(fitter, "data", "atf1504as.json.gz")))
    chip = chip.get("ATF1504AS", chip)
    fuses = read_fuses(sys.argv[1])
    if len(fuses) != 34192:
        sys.exit("not a fuse map of the ATF1504AS")

    def value(option, what):
        code = sum(fuses[n] << i for i, n in enumerate(option["fuses"]))
        names = [name for name, c in option["values"].items() if c == code]
        if not names:
            sys.exit("%s: the fuses have the unknown value %d" % (what, code))
        return names[0]

    # The names the board gives to the pins.
    text = open(os.path.join(HERE, "mapper.v")).read()
    header = text[text.index("module mapper"):text.index(");")]
    direction = {n: d for d, n in re.findall(r"(input|output|inout)\s+wire\s+(\w+)", header)}
    pin_of = {n: p for n, p in re.findall(r"^//PIN: (\w+)\s*: (\d+)", text, re.M)}
    pad_of_pin = {pin: pad for pad, pin in chip["pins"]["TQFP44"].items()}
    port_of_pad = {pad_of_pin[p]: n for n, p in pin_of.items()}

    config = {k: value(o, k) for k, o in chip["config"].items() if "fuses" in o}
    for name, want in (("arming_switch", "armed"), ("jtag_pin_func", "jtag"),
                       ("read_protection", "off"), ("pd1_pin_func", "user"), ("pd2_pin_func", "user")):
        if config[name] != want:
            sys.exit("%s is %s, not %s" % (name, config[name], want))
    jtag = [chip["specials"][n] for n in ("TDI", "TMS", "TCK", "TDO")]

    out = []
    pads = set()

    def source(name):
        """The net a multiplexer selects: a pad, the feedback of a macrocell or a constant."""
        if name.startswith("GND"):
            return "1'b0"
        if name.endswith("_PAD"):
            pads.add(name[:-4])
        return name

    # The switches between the macrocells, and the global nets.
    for name, switch in chip["switches"].items():
        out.append("wire %s = %s;" % (name, source(value(switch["mux"], name))))
    for name, net in chip["globals"].items():
        src = source(value(net["mux"], name)) if "mux" in net else source(chip["specials"]["CLR"] + "_PAD")
        out.append("wire %s = %s%s;" % (name, "~" if value(net["invert"], name) == "on" else "", src))

    cascade = "1'b0"
    for number, (name, cell) in enumerate(chip["macrocells"].items()):
        if number % 8 == 0:
            cascade = "1'b0"
        o = {k: value(x, name + " " + k) for k, x in cell.items() if isinstance(x, dict) and "fuses" in x}
        points = chip["blocks"][cell["block"]]["pterm_points"]
        pt = {}
        for term, (start, end) in cell["pterm_ranges"].items():
            used = [p for p, at in points.items() if fuses[start + at] == 0]
            if o["pt_power"] == "off" and len(used) != end - start:
                sys.exit("%s: product terms used without power" % name)
            wires = set(used)
            if o["pt_power"] == "off" or any(p[:-2] + "_N" in wires for p in used if p.endswith("_P")):
                pt[term] = "1'b0"
            else:
                pt[term] = " & ".join(p if p.endswith("_FLB") else ("~" if p.endswith("_N") else "") + p[:-2]
                                      for p in used) or "1'b1"
        n = name
        for term, expression in pt.items():
            out.append("wire %s_%s = %s;" % (n, term, expression))
        P = {i: "%s_PT%d" % (n, i) for i in range(1, 6)}

        flb, xor = o["pt1_mux"] == "flb", o["pt2_mux"] == "xor"
        total = [cascade]
        if not flb: total.append(P[1])
        if not xor: total.append(P[2])
        y1 = yf = P[1]
        if not flb: y1, yf = "1'b1", "1'b0"
        y2 = P[2] if xor else "1'b1"

        reset = []
        if o["pt3_mux"] == "ar": reset.append(P[3])
        else: total.append(P[3])
        if o["gclr_mux"] == "GCLR": reset.append("GCLR")

        clock, enable = "1'b1", "1'b1"
        if o["pt4_func"] == "ce": clock = o["gclk_mux"]
        if o["pt4_mux"] == "sum": total.append(P[4])
        elif o["pt4_func"] == "ce": enable = P[4]
        else: clock = P[4]

        preset, drive = "1'b0", o["oe_mux"]
        special = o["pt5_mux"] == "as_oe"
        if not special: total.append(P[5])
        elif o["pt5_func"] == "as": preset = P[5]
        if drive == "GND": drive = "1'b0"
        elif drive == "VCC_pt5":
            if o["pt5_func"] == "as": drive = "1'b1"
            elif special: drive = P[5]
            else: drive = None          # not documented

        out.append("wire %s_ST = %s;" % (n, " | ".join(t for t in total if t != "1'b0") or "1'b0"))
        summed, inverted = o["xor_a_mux"] == "sum", o["xor_invert"] == "on"
        a = n + "_ST" if summed else y2
        if o["xor_b_mux"] == "ff_qn": b = "~%s_Q" % n
        elif inverted: b = "1'b1"
        else: b = y2 if summed else y1
        out.append("wire #%d %s_XT = %s(%s ^ %s);" % (ARRAY, n, "~" if inverted else "", a, b))
        cascade = "1'b0" if summed else n + "_ST"
        no_foldback = not summed and o["xor_b_mux"] == "VCC_pt12" and not inverted
        out.append("wire #%d %s_FLB = %s;" % (FOLDBACK, n, "1'b1" if no_foldback else "~(%s)" % yf))

        output_xt = o["o_mux"] == "comb"
        pad_in = cell["pad"] + "_PAD"
        if o["d_mux"] == "comb": d = n + "_XT"
        elif output_xt: d = "%s_FAST" % n
        else:
            d = pad_in
            pads.add(cell["pad"])
        if d.endswith("_FAST"):
            out.append("wire #%d %s = %s;" % (ARRAY, d, P[2]))
        registered = o["fb_mux"] == "sync" or not output_xt or o["xor_b_mux"] == "ff_qn"
        if registered:
            if o["storage"] != "dff":
                sys.exit("%s: a latch, which this model does not have" % n)
            out.append("CELL #(1'b%d) %s_FF (%s_Q, %s, %s, %s, %s, %s);" % (
                o["reset"] == "VCC", n, n, d, clock, " | ".join(reset) or "1'b0", preset, enable))
        out.append("wire %s_FB = %s_%s;" % (n, n, "XT" if o["fb_mux"] == "comb" else "Q"))

        pad = cell["pad"]
        if pad in jtag:
            continue
        port = port_of_pad.get(pad)
        level = "%s_%s" % (n, "XT" if output_xt else "Q")
        if o["output_driver"] == "open_drain" and drive:
            drive, level = "(%s) & ~%s" % (drive, level), "1'b0"
        if drive is None:
            if port:
                sys.exit("%s: undocumented control of the output" % port)
        elif drive == "1'b0":
            if port and direction[port] != "input":
                sys.exit("%s: nothing drives the pin" % port)
        elif port is None:
            if pad in chip["pins"]["TQFP44"]:
                print("jed2v: the unused pin %s is driven" % chip["pins"]["TQFP44"][pad], file=sys.stderr)
        elif direction[port] == "input":
            sys.exit("%s: drives the input %s" % (n, port))
        elif drive == "1'b1":
            if direction[port] == "inout":
                sys.exit("%s: always drives %s" % (n, port))
            out.append("assign #%d %s = %s;" % (OUTPUT, port, level))
        else:
            out.append("assign #%d %s = (%s) ? %s : 1'bz;" % (OUTPUT, port, drive, level))

    for pad in sorted(pads):
        if pad not in port_of_pad:
            print("jed2v: pad %s is read but the board has no signal there; taken as 0" % pad, file=sys.stderr)
        out.insert(0, "wire %s_PAD = %s;" % (pad, port_of_pad.get(pad, "1'b0")))

    print("// Made by jed2v.py from %s.  Do not edit." % os.path.basename(sys.argv[1]))
    print("`timescale 1ns/1ps")
    print("module CELL #(parameter POWER_ON = 1'b0) (output Q, input D, CLK, AR, AS, CE);")
    print("    reg q = POWER_ON;")
    print("    always @(posedge CLK or posedge AR or posedge AS)")
    print("        if (AR) q <= 1'b0; else if (AS) q <= 1'b1; else if (CE) q <= D;")
    print("    assign #%d Q = q;\nendmodule\n" % CLOCK_TO_Q)
    print("module mapper (%s);" % ", ".join("%s wire %s" % (d, n) for n, d in direction.items()))
    declared = {m for line in out for m in re.findall(r"^wire (?:#\d+ )?(\w+)", line)}
    for n in chip["macrocells"]:
        print("wire %s_Q;" % n)
        for suffix in ("PT1", "PT2", "PT3", "PT4", "PT5", "ST", "XT", "FLB", "FB", "FAST"):
            if "%s_%s" % (n, suffix) in declared:
                print("wire %s_%s;" % (n, suffix))
    for name in list(chip["switches"]) + list(chip["globals"]) + sorted(p + "_PAD" for p in pads):
        print("wire %s;" % name)
    for line in out:
        print(re.sub(r"^wire (#\d+ )?(\w+) =", lambda m: "assign %s%s =" % (m[1] or "", m[2]), line))
    print("endmodule")


main()
