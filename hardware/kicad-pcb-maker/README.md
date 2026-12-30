# The same board, laid out with pcb-maker

A trial of [pcb-maker](https://github.com/floitsch/pcb-maker) (snapshot `ebc9c2d747c4`). It has the
schematic, outline and parts of [`../kicad`](../kicad), which stays the board of this project; only
the placement and the tracks are new. Not built or measured, like the original.

![Original on the left, pcb-maker on the right](comparison.png)

| | Original | pcb-maker |
|---|---|---|
| KiCad check | 0 errors, 0 unconnected | 0 errors, 0 unconnected, 1 warning (0.18 mm loose end on GND) |
| Track length | 6082 mm | 5736 mm |
| Vias | 278 | 315 |
| Bends per connection | 3.8 | 3.0 |
| Narrowest track | 0.15 mm | 0.2 mm |
| Capacitor to supply pin, median | 7.1 mm | 4.4 mm |
| 100 nF capacitor to the ESP32's supply pin | 24.3 mm | 2.4 mm |
| Ground copper, front / back | 49 % / 44 % | 31 % / 66 % |
| Pieces of ground copper, front / back | 23 / 3 | 83 / 19 |

The tool placed the capacitors well because `constraints.json` asks for it; nobody asked the
original for it. Routing the original placement with pcb-maker gave no better tracks (6272 mm, 280 vias).

**Keep the three `copper` boxes in `constraints.json`.** Without them the tool ran ground and CPU R/W
around the card edge below the contacts, where the bevel cuts. KiCad's design rule check does not notice.

## Repeat it

From an import of the schematic and the mechanical parts of the original:

    pcb-maker import-kicad-netlist ../kicad/nes-esp32-tetris.kicad_sch work nes-esp32-tetris \
        --footprints-from ../kicad/nes-esp32-tetris.kicad_pcb \
        --mechanical-from ../kicad/nes-esp32-tetris.kicad_pcb \
        --stackup-from ../kicad/nes-esp32-tetris.kicad_pcb --mechanical-hold U1,J2,J3,J4
    cp constraints.json router.json layout.json work/
    pcb-maker layout-kicad-board work nes-esp32-tetris out work/router.json work/layout.json

The result is in `out/result`.
