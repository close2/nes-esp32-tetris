"""The circuit: every part, its nets, its place on the board and on the sheet.

Both the schematic generator and the board generator read this file, so the
two always describe the same circuit.
"""

import uuid

import geometry as g

PROJECT = "nes-esp32-tetris"
TITLE = "NES Tetris tournament cartridge"
REV = "A"
DATE = "2026-12-29"
NS = uuid.UUID("3b0c5c59-0c0e-4e6f-9a0b-1d2f7e6a9c41")


def uid(*parts):
    return str(uuid.uuid5(NS, "/".join(str(p) for p in parts)))


# Footprints -----------------------------------------------------------------
FP_R0603 = "Resistor_SMD:R_0603_1608Metric_Pad0.98x0.95mm_HandSolder"
FP_R1206 = "Resistor_SMD:R_1206_3216Metric_Pad1.30x1.75mm_HandSolder"
FP_C0805 = "Capacitor_SMD:C_0805_2012Metric_Pad1.18x1.45mm_HandSolder"
FP_C1210 = "Capacitor_SMD:C_1210_3225Metric_Pad1.33x2.70mm_HandSolder"
FP_LED = "LED_SMD:LED_1206_3216Metric_Pad1.42x1.75mm_HandSolder"
FP_SOD123 = "Diode_SMD:D_SOD-123"
FP_SOIC8 = "Package_SO:SOIC-8_3.9x4.9mm_P1.27mm"
FP_SOIC16 = "Package_SO:SOIC-16_3.9x9.9mm_P1.27mm"
FP_SOT23 = "Package_TO_SOT_SMD:SOT-23"
FP_PLCC32 = "Package_LCC:PLCC-32_11.4x14.0mm_P1.27mm"
FP_TQFP44 = "Package_QFP:TQFP-44_10x10mm_P0.8mm"
FP_HDR6 = "Connector_PinHeader_2.54mm:PinHeader_1x06_P2.54mm_Vertical"
FP_HDR4 = "Connector_PinHeader_2.54mm:PinHeader_1x04_P2.54mm_Vertical"
FP_JUMPER = "Jumper:SolderJumper-2_P1.3mm_Open_RoundedPad1.0x1.5mm"
FP_TP = "TestPoint:TestPoint_Pad_D1.5mm"
FP_ESP = PROJECT + ":ESP32-WROOM-32E_TightCourtyard"
FP_EDGE = PROJECT + ":NES_CardEdge_72"

# Where each part comes from
INV = "inventory"
BUY = "buy"
COMMON = "common value"


class Part:
    def __init__(self, ref, value, sym, fp, pins, pos, rot=0, sch=(0, 0), srot=0,
                 src=INV, mpn="", note="", dnp=False, group="", quiet=()):
        self.ref, self.value, self.sym, self.fp = ref, value, sym, fp
        self.pins = {str(k): v for k, v in pins.items()}
        self.pos, self.rot = pos, rot
        self.sch, self.srot = sch, srot
        self.src, self.mpn, self.note, self.dnp, self.group = src, mpn, note, dnp, group
        self.quiet = {str(q) for q in quiet}     # pins drawn without a net label
        self.uuid = uid("sym", ref)


PARTS = []
TEXTS = []        # (x, y, text, size) notes on the schematic sheet
LINKS = []        # (ref, pin, ref, pin) drawn as a wire instead of two labels
_count = {}


def ref(prefix):
    _count[prefix] = _count.get(prefix, 0) + 1
    return "%s%d" % (prefix, _count[prefix])


def add(*a, **k):
    p = Part(*a, **k)
    PARTS.append(p)
    return p


def R(value, a, b, pos, rot=0, sch=(0, 0), srot=0, big=False, **k):
    if "src" not in k:
        k["src"] = COMMON if big else INV
    if "mpn" not in k and not big:
        k["mpn"] = {"1k": "CRG0603F1K0", "470": "ERJ-3GEYJ471V", "100": "RU1608FR100CS"}[value]
    return add(ref("R"), value, "Device:R", FP_R1206 if big else FP_R0603,
               {1: a, 2: b}, pos, rot, sch, srot, **k)


def C(value, a, b, pos, rot=0, sch=(0, 0), fp=FP_C0805, **k):
    if "mpn" not in k:
        k["mpn"] = {"100n": "KGM21KR51H104KU", "10u": "CL21A106KOQNNNG"}[value]
    return add(ref("C"), value, "Device:C", fp, {1: a, 2: b}, pos, rot, sch, 0, **k)


M = 2.54  # schematic grid


def by_name(names, nets):
    """Pin dict from {pin number: pin name} and {pin name: net}."""
    missing = set(nets) - set(names.values())
    if missing:
        raise KeyError("no such pin: %s" % sorted(missing))
    return {num: nets.get(name) for num, name in names.items()}


# ------------------------------------------------------------ cartridge edge ---
# Signal on each contact, from the NESdev wiki "Cartridge connector".
EDGE = {
    1: "GND", 2: "CPU_A11", 3: "CPU_A10", 4: "CPU_A9", 5: "CPU_A8", 6: "CPU_A7", 7: "CPU_A6",
    8: "CPU_A5", 9: "CPU_A4", 10: "CPU_A3", 11: "CPU_A2", 12: "CPU_A1", 13: "CPU_A0",
    14: "CPU_RW", 15: None, 16: None, 17: None, 18: None, 19: None, 20: None,
    21: "PPU_RD_N", 22: "CIRAM_A10", 23: "PPU_A6", 24: "PPU_A5", 25: "PPU_A4", 26: "PPU_A3",
    27: "PPU_A2", 28: "PPU_A1", 29: "PPU_A0", 30: "PPU_D0", 31: "PPU_D1", 32: "PPU_D2",
    33: "PPU_D3", 34: "CIC_TO_PAK", 35: "CIC_TO_MB", 36: "+5V",
    37: None, 38: "M2", 39: "CPU_A12", 40: "CPU_A13", 41: "CPU_A14", 42: "CPU_D7",
    43: "CPU_D6", 44: "CPU_D5", 45: "CPU_D4", 46: "CPU_D3", 47: "CPU_D2", 48: "CPU_D1",
    49: "CPU_D0", 50: "ROMSEL_N", 51: None, 52: None, 53: None, 54: None, 55: None,
    56: "PPU_WR_N", 57: "PPU_A13_N", 58: "PPU_A13_N", 59: "PPU_A7", 60: "PPU_A8",
    61: "PPU_A9", 62: "PPU_A11", 63: "PPU_A10", 64: "PPU_A12", 65: "PPU_A13",
    66: "PPU_D7", 67: "PPU_D6", 68: "PPU_D5", 69: "PPU_D4", 70: "CIC_RST", 71: "CIC_CLK",
    72: "GND",
}
EDGE_NAMES = {
    1: "GND", 14: "CPU R/W", 15: "/IRQ", 16: "EXP0", 17: "EXP1", 18: "EXP2", 19: "EXP3",
    20: "EXP4", 21: "PPU /RD", 22: "CIRAM A10", 34: "CIC toPak", 35: "CIC toMB", 36: "+5V",
    37: "SYSTEM CLK", 38: "M2", 50: "/ROMSEL", 51: "EXP9", 52: "EXP8", 53: "EXP7",
    54: "EXP6", 55: "EXP5", 56: "PPU /WR", 57: "CIRAM /CE", 58: "PPU /A13", 70: "CIC +RST",
    71: "CIC CLK", 72: "GND",
}
for _n, _net in EDGE.items():
    if _n not in EDGE_NAMES:
        EDGE_NAMES[_n] = _net.replace("_", " ")

JX, JY = 60.96, 190.5
TEXTS.append((JX - 25.4, JY - 53.34,
              "CARTRIDGE EDGE  1 to 36 front (label side), 37 to 72 back",
              2.5))
add("J1", "NES cartridge edge", PROJECT + ":NES_CardEdge_72", FP_EDGE, EDGE, (0.0, 0.0), 0,
    (JX, JY), src="-",
    note="Gold fingers on the board itself: order ENIG or hard gold and a bevelled edge. "
         "CIRAM /CE (57) is tied to PPU /A13 (58), as on every board without extra video RAM.")

# ------------------------------------------------------------------ power ---
SX, SY = 449.58, 55.88
TEXTS.append((SX - 10.16, SY - 22.86,
              "POWER  5 V from the console; 3.3 V for the ESP32 behind a 1 ohm / 100 uF filter",
              2.5))
C("10u", "+5V", "GND", (-46.6, 13.6), 90, (SX, SY + 2 * M),
  note="Next to the +5V contact")
R("1R", "+5V", "VLDO", (-11.0, 51.0), 0, (SX + 10 * M, SY - 2 * M), 90, big=True,
  src=INV, mpn="RNCP1206FTD1R00",
  note="With the capacitors behind it: keeps the current steps of the radio "
       "off the 5 V rail of the console")
C("10u", "VLDO", "GND", (-16.6, 46.0), 90, (SX + 16 * M, SY + 2 * M))
C("100u", "VLDO", "GND", (-11.0, 40.2), 0, (SX + 22 * M, SY + 2 * M), fp=FP_C1210,
  mpn="1210 100uF 16V")
add("U2", "AP2115M-3.3", PROJECT + ":AP2115M-3.3", FP_SOIC8,
    {1: "+3V3", 2: None, 3: None, 4: None, 5: "VLDO", 6: "GND", 7: "GND", 8: "VLDO"},
    (-11.0, 46.0), 0, (SX + 34 * M, SY), mpn="AP2115M-3.3TRG1")
C("10u", "+3V3", "GND", (-5.4, 46.0), 90, (SX + 44 * M, SY + 2 * M))
C("100u", "+3V3", "GND", (-19.0, 40.2), 0, (SX + 50 * M, SY + 2 * M), fp=FP_C1210,
  mpn="1210 100uF 16V", note="Holds the rail up during radio bursts")
add("D1", "1N5819", "Device:D_Schottky", FP_SOD123, {1: "+5V", 2: "PROG_5V"},
    (46.6, 54.8), 90, (SX + 62 * M, SY - 2 * M), 0, mpn="1N5819 SOD-123",
    note="Power from the serial adapter on the bench; blocks the console's 5 V "
         "from flowing back into the adapter")

# ------------------------------------------------------------------ flash ---
FLASH = {1: "A18", 2: "A16", 3: "A15", 4: "A12", 5: "A7", 6: "A6", 7: "A5", 8: "A4", 9: "A3",
         10: "A2", 11: "A1", 12: "A0", 13: "D0", 14: "D1", 15: "D2", 16: "GND", 17: "D3",
         18: "D4", 19: "D5", 20: "D6", 21: "D7", 22: "CE", 23: "A10", 24: "OE", 25: "A11",
         26: "A9", 27: "A8", 28: "A13", 29: "A14", 30: "A17", 31: "PGM", 32: "VCC"}
SLOT = {"A15": "SLOT0", "A16": "SLOT1", "A17": "SLOT2", "A18": "SLOT3"}
FLASH_NOTE = ("5 V parallel flash, 512 KB = 16 slots of 32 KB. SST39SF010A (4 slots) "
              "fits too. Check the exact order code: some are discontinued.")

FX, FY = 220.98, 109.22
TEXTS.append((FX - 30.48, FY - 40.64,
              "PROGRAM FLASH  on the CPU bus. A15 to A18 select the slot", 2.5))
prg = {"A%d" % i: "CPU_A%d" % i for i in range(15)}
prg.update({"D%d" % i: "CPU_D%d" % i for i in range(8)})
prg.update(SLOT)
prg.update({"CE": "ROMSEL_N", "OE": "PRG_OE_N", "PGM": "PRG_WE_N", "VCC": "+5V", "GND": "GND"})
add("U3", "SST39SF040", "Memory_Flash:SST39SF040", FP_PLCC32, by_name(FLASH, prg),
    (28.0, 15.0), 0, (FX, FY), src=BUY, mpn="SST39SF040-70-4C-NHE", note=FLASH_NOTE)
C("100n", "+5V", "GND", (19.0, 25.2), 0, (FX + 22 * M, FY - 10 * M))
R("10k", "+5V", "ROMSEL_N", (15.6, 29.4), 0, (FX + 30 * M, FY - 10 * M), 0, big=True,
  note="Keeps the program flash deselected on the bench, where nothing drives the CPU bus. "
       "M2 is held low there by its sense divider, so the mapper keeps its power-on state.")

GX, GY = 220.98, 246.38
TEXTS.append((GX - 30.48, GY - 40.64,
              "CHARACTER FLASH  on the PPU bus. A12 to A14 come from the mapper", 2.5))
chr_ = {"A%d" % i: "PPU_A%d" % i for i in range(12)}
chr_.update({"A12": "CHR_A12", "A13": "CHR_A13", "A14": "CHR_A14"})
chr_.update({"D%d" % i: "PPU_D%d" % i for i in range(8)})
chr_.update(SLOT)
chr_.update({"CE": "PPU_A13", "OE": "PPU_RD_N", "PGM": "CHR_WE_N", "VCC": "+5V", "GND": "GND"})
add("U4", "SST39SF040", "Memory_Flash:SST39SF040", FP_PLCC32, by_name(FLASH, chr_),
    (-24.0, 15.0), 0, (GX, GY), src=BUY, mpn="SST39SF040-70-4C-NHE", note=FLASH_NOTE)
C("100n", "+5V", "GND", (-15.0, 25.2), 0, (GX + 22 * M, GY - 10 * M))

# ------------------------------------------------------------------- CPLD ---
CPLD_IO = {1: "TDI", 7: "TMS", 26: "TCK", 32: "TDO", 4: "GND", 16: "GND", 24: "GND",
           36: "GND", 9: "VCC", 17: "VCC", 29: "VCC", 41: "VCC",
           37: "GCLK1", 38: "OE1", 39: "GCLR", 40: "OE2"}
for _n in (2, 3, 5, 6, 8, 10, 11, 12, 13, 14, 15, 18, 19, 20, 21, 22, 23, 25, 27, 28, 30, 31,
           33, 34, 35, 42, 43, 44):
    CPLD_IO[_n] = "IO%d" % _n
# What the mapper does on each pin.  hardware/cpld/ uses the same table.
CPLD_PINS = {
    "GCLK1": "M2", "OE1": "ROMSEL_N", "GCLR": "CPU_RW", "OE2": "PPU_WR_N",
    "IO2": "PPU_A10", "IO3": "PPU_A11", "IO5": "PPU_A12", "IO6": "CHR_A12",
    "IO8": "CHR_A13", "IO10": "CHR_A14", "IO11": "CHR_WE_N",
    "IO12": "CIRAM_A10", "IO13": "SLOT0", "IO14": "SLOT1", "IO15": "SLOT2", "IO18": "SLOT3",
    "IO19": "CPU_D0", "IO20": "CPU_D1", "IO21": "CPU_D7", "IO22": "CPU_A13",
    "IO23": "CPU_A14", "IO25": "PRG_OE_N", "IO27": "PRG_WE_N",
    "IO28": "LINK_SCK5", "IO30": "LINK_MOSI5", "IO31": "LINK_CS5", "IO33": "LINK_MISO",
    "IO34": "LINK_READY", "IO35": "LINK_ATTN", "IO42": "CPLD_AUX5", "IO43": "CPU_D2",
    "TDI": "JTAG_TDI", "TMS": "JTAG_TMS", "TCK": "JTAG_TCK", "TDO": "JTAG_TDO5",
    "VCC": "+5V", "GND": "GND",
}
KX, KY = 355.6, 170.18
TEXTS.append((KX - 45.72, KY - 50.8,
              "MAPPER  the part of Nintendo's MMC1 that Tetris and Dr. Mario use, the slot "
              "register and the link to the ESP32", 2.5))
add("U5", "ATF1504AS-10AU44", "CPLD_Microchip:ATF1504AS-xAx44", FP_TQFP44,
    by_name(CPLD_IO, CPLD_PINS), (2.0, 19.0), 0, (KX, KY), src=BUY, mpn="ATF1504AS-10AU44",
    note="5 V CPLD, 64 macrocells. Programmed through J3. Pin 44 is free.")
for _i, _pos in enumerate([(-6.8, 26.6), (10.8, 26.6), (-6.8, 11.4), (10.8, 11.4)]):
    C("100n", "+5V", "GND", _pos, 0, (KX + (28 + 6 * _i) * M, KY - 14 * M))
R("10k", "JTAG_TCK", "GND", (13.4, 16.0), 90, (KX + 28 * M, KY + 12 * M), 0, big=True,
  note="Keeps the JTAG clock quiet when nothing drives it. Ten times the series "
       "resistor from the ESP32, so that its 3.3 V still arrive as 3.0 V")
R("1k", "LINK_ATTN", "GND", (13.4, 21.0), 90, (KX + 34 * M, KY + 12 * M), 0,
  note="No take-over request while the ESP32 starts")

# ------------------------------------------------------------------ ESP32 ---
UX, UY = 546.1, 180.34
TEXTS.append((UX - 66.04, UY - 55.88,
              "CONTROLLER  ESP32-WROOM-32E running Toit: Bluetooth gateway, never on the NES bus",
              2.5))
esp = {n: None for n in range(1, 40)}
ESP_NETS = {
    1: "GND", 15: "GND", 38: "GND", 39: "GND", 2: "+3V3", 3: "EN",
    6: "M2_SENSE", 7: "JTAG_TDO", 8: "I2C_SDA", 9: "I2C_SCL",
    10: "SR_DATA", 11: "SR_CLK", 12: "SR_LATCH", 13: "CPLD_AUX", 16: "PROG_EN",
    24: "LED", 25: "IO0", 26: "ESP_TDI", 27: "ESP_TCK", 28: "ESP_TMS",
    29: "LINK_CS", 30: "LINK_SCK", 31: "LINK_MISO", 33: "LINK_READY",
    34: "UART_RX", 35: "UART_TX", 36: "LINK_ATTN", 37: "LINK_MOSI",
}
esp.update(ESP_NETS)
add("U1", "ESP32-WROOM-32E", "RF_Module:ESP32-WROOM-32", FP_ESP, esp,
    (g.MODULE_CX, g.MODULE_TOP - g.MODULE_H / 2), 0, (UX, UY),
    mpn="ESP32-WROOM-32E", note="Any ESP32-WROOM-32 fits. Antenna at the top edge; "
                                  "no copper below it.")
C("100n", "+3V3", "GND", (-20.4, 46.0), 90, (UX - 22 * M, UY - 16 * M))
C("10u", "+3V3", "GND", (-20.4, 51.0), 90, (UX - 28 * M, UY - 16 * M))
R("1k", "+3V3", "EN", (-20.4, 55.6), 90, (UX - 22 * M, UY - 6 * M),
  note="EN pull-up; with the 10u capacitor gives a 10 ms power-on delay")
C("10u", "EN", "GND", (-20.4, 60.2), 90, (UX - 28 * M, UY - 6 * M))

# Level dividers: 5 V outputs of the mapper down to 3.4 V for the ESP32.
DVX, DVY = 320.04, 299.72
TEXTS.append((DVX - 45.72, DVY - 20.32,
              "LEVELS  5 V -> 3.4 V dividers towards the ESP32. The other direction needs "
              "none: 3.3 V is a valid high for the 5 V parts", 2.5))
for _i, (_hi, _lo, _x) in enumerate([("LINK_SCK5", "LINK_SCK", -17.0),
                                     ("LINK_MOSI5", "LINK_MOSI", -13.6),
                                     ("LINK_CS5", "LINK_CS", -10.2),
                                     ("JTAG_TDO5", "JTAG_TDO", -6.8)]):
    R("470", _hi, _lo, (_x, 34.6), 90, (DVX + _i * 16 * M, DVY), 0)
    R("1k", _lo, "GND", (_x, 30.6), 90, (DVX + _i * 16 * M, DVY + 8 * M), 0)
R("10k", "M2", "M2_SENSE", (-2.6, 33.0), 90, (DVX + 64 * M, DVY), 0, big=True,
  note="High values: the CPU drives M2 only weakly")
R("22k", "M2_SENSE", "GND", (0.4, 33.0), 90, (DVX + 64 * M, DVY + 8 * M), 0, big=True)
R("470", "CPLD_AUX5", "CPLD_AUX", (3.4, 30.2), 0, (DVX + 80 * M, DVY), 0,
  note="Mapper output: high while a game runs. Divider with the 1k below")
for _i, (_a, _b, _x) in enumerate([("ESP_TCK", "JTAG_TCK", 12.0), ("ESP_TMS", "JTAG_TMS", 15.4),
                                   ("ESP_TDI", "JTAG_TDI", 18.8)]):
    R("1k", _a, _b, (_x, 55.4), 90, (DVX + (96 + 16 * _i) * M, DVY), 0,
      note="Limits the current into the ESP32 when a 5 V programmer drives J3")

# ------------------------------------------------- bench programming chain ---
BX, BY = 60.96, 500.38
TEXTS.append((BX - 20.32, BY - 35.56,
              "BENCH PROGRAMMING  four shift registers play CPU for the first write of the "
              "loader. Outputs are off unless JP1 is closed: never close it for use in a console",
              2.5))
HCT595 = {1: "QB", 2: "QC", 3: "QD", 4: "QE", 5: "QF", 6: "QG", 7: "QH", 8: "GND", 9: "QH'",
          10: "~{SRCLR}", 11: "SRCLK", 12: "RCLK", 13: "~{OE}", 14: "SER", 15: "QA", 16: "VCC"}
SR_BITS = [
    ["CPU_A%d" % i for i in range(8)],
    ["CPU_A%d" % i for i in range(8, 15)] + ["CPU_RW"],
    ["CPU_D%d" % i for i in range(8)],
    ["M2", "ROMSEL_N", None, None, None, None, None, None],
]
SR_POS = [(15.0, 36.0), (27.0, 36.0), (39.0, 36.0), (39.0, 46.6)]
for _i, _bits in enumerate(SR_BITS):
    nets = {"Q" + "ABCDEFGH"[_b]: _n for _b, _n in enumerate(_bits)}
    nets.update({"VCC": "+5V", "GND": "GND", "~{SRCLR}": "+5V", "SRCLK": "SR_CLK",
                 "RCLK": "SR_LATCH", "~{OE}": "SR_OE_N",
                 "SER": "SR_DATA" if _i == 0 else "SR_Q%d" % _i,
                 "QH'": "SR_Q%d" % (_i + 1) if _i < 3 else None})
    add("U%d" % (7 + _i), "74HCT595", "74xx:74HCT595", FP_SOIC16, by_name(HCT595, nets),
        SR_POS[_i], 90, (BX + _i * 50 * M, BY), src=BUY, mpn="74HCT595D",
        note="Must be HCT: the HC type does not accept 3.3 V inputs at a 5 V supply")
    cpos = (SR_POS[_i][0], SR_POS[_i][1] + 5.2) if _i < 3 else (30.6, 46.6)
    C("100n", "+5V", "GND", cpos, 0 if _i < 3 else 90, (BX + (_i * 50 + 16) * M, BY - 8 * M))
QX, QY = BX + 204 * M, BY
add("Q1", "2N7002", "Transistor_FET:2N7002", FP_SOT23, {1: "PROG_EN", 2: "GND", 3: "SR_OE_Q"},
    (25.4, 47.0), 0, (QX, QY), mpn="2N7002")
add("JP1", "BENCH", "Jumper:SolderJumper_2_Open", FP_JUMPER, {1: "SR_OE_Q", 2: "SR_OE_N"},
    (21.0, 47.0), 0, (QX + 10 * M, QY - 4 * M), 0, src="-",
    note="Solder bridge. Closed only for programming on the bench.")
R("1k", "PROG_EN", "GND", (25.4, 50.6), 0, (QX - 8 * M, QY + 6 * M), 0)
R("1k", "+5V", "SR_OE_N", (21.0, 50.6), 0, (QX + 20 * M, QY - 10 * M), 0,
  note="Shift register outputs off by default")

# ------------------------------------------------------------- lockout chip ---
LX, LY = 60.96, 381.0
TEXTS.append((LX - 25.4, LY - 35.56, "LOCKOUT CHIP  front-loading consoles only", 2.5))
add("U6", "ATtiny13A", "MCU_Microchip_ATtiny:ATtiny13A-S", FP_SOIC8,
    {1: "CIC_RESET_N", 2: "CIC_CLK", 3: None, 4: "GND", 5: "CIC_TO_MB", 6: "CIC_TO_PAK",
     7: "CIC_RST", 8: "+5V"}, (-41.5, 7.0), 90, (LX, LY), src=BUY, mpn="ATTINY13A-SSU",
    note="Runs krikzz' avrciczz (multi-region). Not needed in a top-loader. "
         "Fuses: external clock, 0 ms start-up.")
C("100n", "+5V", "GND", (-36.2, 9.0), 90, (LX + 14 * M, LY - 12 * M))
R("1k", "+5V", "CIC_RESET_N", (-36.2, 4.6), 0, (LX - 14 * M, LY - 10 * M), 0)
add("TP1", "RESET", "Connector:TestPoint", FP_TP, {1: "CIC_RESET_N"}, (-36.2, 13.2), 0,
    (LX - 20 * M, LY - 2 * M), 90, src="-",
    note="Reset of U6 for in-circuit programming; the other signals are on the card edge")

# --------------------------------------------------- connectors and status ---
PX, PY = 449.58, 381.0
TEXTS.append((PX - 10.16, PY - 35.56,
              "CONNECTORS  J2 serial adapter (Toit firmware), J3 JTAG of the mapper, "
              "J4 display (later)", 2.5))
add("J2", "Serial: GND 5V EN IO0 TX RX", "Connector_Generic:Conn_01x06", FP_HDR6,
    {1: "GND", 2: "PROG_5V", 3: "EN", 4: "IO0", 5: "UART_TX", 6: "UART_RX"},
    (30.6, 61.6), 90, (PX, PY), 180, src="-",
    note="3.3 V serial adapter. Leave unpopulated and use a clip, or fit a low header. "
         "Hold IO0 low at reset to flash.")
add("J3", "JTAG: GND 5V TCK TDO TMS TDI", "Connector_Generic:Conn_01x06", FP_HDR6,
    {1: "GND", 2: "+5V", 3: "JTAG_TCK", 4: "JTAG_TDO5", 5: "JTAG_TMS", 6: "JTAG_TDI"},
    (12.0, 61.6), 90, (PX + 40 * M, PY), 180, src="-",
    note="5 V JTAG of the mapper (ATDH1150USB or compatible)")
add("J4", "Display: GND 3V3 SCL SDA", "Connector_Generic:Conn_01x04", FP_HDR4,
    {1: "GND", 2: "+3V3", 3: "I2C_SCL", 4: "I2C_SDA"},
    (-17.0, 62.0), 90, (PX + 80 * M, PY), 180, src="-",
    note="For an I2C OLED that shows the name and hash of the image")
_r = R("470", "LED", "LED_A", (8.4, 44.0), 90, (PX + 100 * M, PY + 12 * M), 90)
add("D2", "green", "Device:LED", FP_LED, {1: "GND", 2: "LED_A"}, (8.4, 48.6), 90,
    (PX + 110 * M, PY + 12 * M), 180, mpn="1206 LED green", note="Status", quiet=(2,))
LINKS.append((_r.ref, 2, "D2", 2))

# PWR_FLAGs so that ERC knows the rails are driven
FLAGS = [("GND", (SX - 6 * M, SY + 10 * M), 0), ("+5V", (SX - 6 * M, SY - 6 * M), 180),
         ("PROG_5V", (SX + 70 * M, SY - 2 * M), 270), ("VLDO", (SX + 16 * M, SY - 6 * M), 180)]
POWER_NETS = {"GND": "power:GND", "+3V3": "power:+3V3", "+5V": "power:+5V"}

# Added after the first routing; last, so that the other references stay.
R("1k", "LINK_READY", "GND", (16.0, 18.5), 90, (KX + 40 * M, KY + 12 * M), 0,
  note="No command offered while the ESP32 starts or has no program")
R("1k", "CPLD_AUX", "GND", (3.8, 32.8), 0, (DVX + 80 * M, DVY + 8 * M), 0,
  note="Lower half of the divider for the run signal")

GPIO = {
    "LINK_SCK": "GPIO18 in", "LINK_MOSI": "GPIO23 in (NES to ESP32)",
    "LINK_MISO": "GPIO19 out (ESP32 to NES)", "LINK_CS": "GPIO5 in",
    "LINK_READY": "GPIO21 out", "LINK_ATTN": "GPIO22 out", "CPLD_AUX": "GPIO14",
    "M2_SENSE": "GPIO34 in", "SR_DATA": "GPIO25", "SR_CLK": "GPIO26", "SR_LATCH": "GPIO27",
    "PROG_EN": "GPIO13", "ESP_TCK": "GPIO16", "ESP_TMS": "GPIO17", "ESP_TDI": "GPIO4",
    "JTAG_TDO": "GPIO35 in", "I2C_SDA": "GPIO32", "I2C_SCL": "GPIO33", "LED": "GPIO2",
    "UART_TX": "GPIO1 (TXD0)", "UART_RX": "GPIO3 (RXD0)", "IO0": "GPIO0 (boot)",
}


def nets():
    out = {}
    for p in PARTS:
        for pin, net in p.pins.items():
            if net:
                out.setdefault(net, []).append((p.ref, pin))
    return out


if __name__ == "__main__":
    n = nets()
    print(len(PARTS), "parts,", len(n), "nets")
    for name, pins in sorted(n.items()):
        if len(pins) < 2:
            print("single-pin net:", name, pins)
