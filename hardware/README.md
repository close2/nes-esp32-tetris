# Hardware

Board revision A: 100 mm x 65.5 mm, 2 layers, 1.2 mm thick, ENIG, bevelled card edge.

Everything in `kicad/` is generated. Change `gen/design.py` (parts, nets, the few fixed positions,
which capacitor belongs to which pin) or `gen/geometry.py` (outline) and run:

```
./build.sh        # schematic, board (placed, routed, checked), bill of materials
./build.sh sch    # schematic only
```

It needs KiCad 10. [pcb-maker](https://github.com/floitsch/pcb-maker) places the parts and draws the
tracks; the script fetches it. That takes a few minutes and replaces anything done by hand. The same
input gives the same board, but a small change can move many parts: look at the result.

State of the checks: schematic 0 errors, netlist equal to `design.py`, board 0 errors, 0 unconnected and
no difference to the schematic. `gen/check_board.py` also looks at what KiCad does not check: copper
where the edge around the contacts is bevelled.

| File | What |
|---|---|
| `nes-esp32-tetris-schematic.pdf` | schematic |
| `kicad/` | KiCad project |
| `bom.csv` | bill of materials, with what is not in the inventory |
| `cpld/` | the logic for the CPLD, see [cpld/README.md](cpld/README.md) |

How the board compares with the first one, placed by hand: [../docs/board-layout.md](../docs/board-layout.md).

## To buy

| Part | Count | Note |
|---|---|---|
| SST39SF040 (PLCC-32) | 2 | 5 V parallel flash |
| ATF1504AS-10AU44 | 1 | 5 V CPLD |
| 74HCT595 (SOIC-16) | 4 | must be HCT; only for writing the first loader on the bench |
| ATtiny13A (SOIC-8) | 1 | lockout chip, front-loaders only |
| 10 k, 22 k resistors 1206 | 3, 1 | |

## Before ordering

Read "Open work" in [../docs/design.md](../docs/design.md). The pin assignment of the CPLD is confirmed
by its fitter. The height of the parts is not checked against a shell.
