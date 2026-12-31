# Two layouts of the board

The first board was placed by hand and routed with fastroute. The present one, in
[../hardware/kicad](../hardware/kicad), has the same circuit, outline and connectors, but
[pcb-maker](https://github.com/floitsch/pcb-maker) placed the parts and drew the tracks. The first board
is in the history, in commit `ad639ad`. Neither was built or measured.

![First board on the left, present board on the right](board-comparison.png)

| | First board | Present board |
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

The gain is in the places of the parts, above all the capacitors, and pcb-maker was asked for that (`near`
in `design.py`); nobody asked for it on the first board. On the placement of the first board its tracks
were no better (6272 mm, 280 vias).

**Keep `BEVEL` in `geometry.py`.** Without it pcb-maker ran ground and CPU R/W around the card edge below
the contacts, where the bevel cuts. KiCad's design rule check does not notice; `check_board.py` does.
