"""Geometry of the cartridge board.

All dimensions in millimetres.  Board coordinates: origin in the middle of the
card edge, at the line where the edge connector tongue starts.  x to the
right, y away from the connector, both seen from the label (front) side of
the cartridge.

WHERE THE NUMBERS COME FROM (nothing here was measured by us):

* Outline, notches, holes and the 72 contact pads: the NESdev wiki page
  "NES cartridge dimensions" and its KiCad files
  (github.com/Gumball2415/NES-Famicom-Cartridge-Dimensions), measured on a
  NES-EWROM-01 board with callipers (+-0.05 mm).
* Board height: the wiki's "cutout 4" (65.5 mm), the shortest size that still
  has the two holes for the posts of the shell.
"""

HALF_W = 50.0            # board is 100 mm wide
HEIGHT = 65.5            # from the base of the tongue to the top edge
TONGUE_HALF_W = 46.75    # card edge is 93.5 mm wide
TONGUE_DEPTH = 14.5
THICKNESS = 1.2

# Outline, counter-clockwise from the bottom right corner of the tongue.
OUTLINE = [
    (TONGUE_HALF_W, -TONGUE_DEPTH), (TONGUE_HALF_W, 0.0), (HALF_W, 0.0),
    # right-hand notch
    (HALF_W, 19.5), (48.5, 19.5), (48.5, 25.5), (45.0, 25.5), (45.0, 28.0), (HALF_W, 28.0),
    (HALF_W, HEIGHT), (-HALF_W, HEIGHT),
    # left-hand notch
    (-HALF_W, 25.5), (-45.0, 25.5), (-45.0, 23.0), (-48.5, 23.0), (-48.5, 17.0), (-HALF_W, 17.0),
    (-HALF_W, 0.0), (-TONGUE_HALF_W, 0.0), (-TONGUE_HALF_W, -TONGUE_DEPTH),
]

# Holes for the posts of the shell: (x, y, diameter)
HOLES = [(0.0, 53.5, 5.0), (5.5, 63.0, 3.0)]
# Pegs of the shell next to the board edge: nothing tall here (x, y, radius)
SHELL_PEGS = [(-45.95, 33.3, 2.5), (45.95, 33.3, 2.5)]

# Contact pads.  Pads 1 to 36 are on the front (label side), pad 1 on the
# right.  Pads 37 to 72 are on the back, pad 37 behind pad 1.
PAD_PITCH = 2.5
PAD_W = 2.0
PAD_END_W = 3.0          # pads 1, 36, 37 and 72 (ground and power)
PAD_H = 12.0
PAD_Y = -7.5             # centre: the pads start 1.5 mm below the tongue base
PAD_END_X = 44.25
PAD_2_X = 41.25

# Below and beside the contacts, where the edge is bevelled and slides into the
# connector: no copper but the contacts (x0, x1, y0, y1)
BEVEL_W = 0.9
_OUT = 0.25              # a little past the edge
BEVEL = [
    (-TONGUE_HALF_W - _OUT, TONGUE_HALF_W + _OUT, -TONGUE_DEPTH - 0.2, -TONGUE_DEPTH + BEVEL_W),
    (-TONGUE_HALF_W - _OUT, -TONGUE_HALF_W + BEVEL_W, -TONGUE_DEPTH - 0.2, -1.1),
    (TONGUE_HALF_W - BEVEL_W, TONGUE_HALF_W + _OUT, -TONGUE_DEPTH - 0.2, -1.1),
]


def pad_x(n):
    """x of contact n (1 to 72)."""
    i = (n - 1) % 36          # 0 to 35 along the edge, right to left
    if i == 0:
        return PAD_END_X
    if i == 35:
        return -PAD_END_X
    return PAD_2_X - (i - 1) * PAD_PITCH


def pad_w(n):
    return PAD_END_W if (n - 1) % 36 in (0, 35) else PAD_W


# ESP32 module: 18 x 25.5 mm, antenna at the top edge of the board
MODULE_CX = -33.0
MODULE_TOP = HEIGHT - 0.2
MODULE_W = 18.0
MODULE_H = 25.5
ANTENNA_H = 6.5           # no copper under the top 6.5 mm of the module
