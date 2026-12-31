# nes-esp32-tetris

An open-hardware NES cartridge for Tetris tournaments (sized for Dr. Mario as well). It holds up to 14 game images — such as unmodified, tournament, or training builds — in 5 V flash memory. An ESP32 on the cartridge, programmed in [Toit](https://toitlang.org), receives images over Bluetooth Low Energy and selects which slot runs.

> [!IMPORTANT]
> **Status: design stage (board revision A). Nothing has been built.**
> Everything in this repository is tested in simulation only. No chip has been programmed, and the 6502 loader has not run on a real or emulated NES.

| Part | State |
|---|---|
| Schematic and board | Pass KiCad checks (0 errors, 0 unconnected) |
| ESP32 firmware (Toit) | Compiles; host tests pass against a model of the loader |
| CPLD mapper logic (Verilog) | Fits the chip with the board's pins (29 of 64 macrocells); source and the fuse map read back pass directed tests and a replay of 850,000 cycles; **no chip programmed** |
| NES loader (6502 assembly) | Passes simulation tests; **not yet run on a real or emulated NES** |
| Phone app (Flutter) | Passes its tests against a model of the cartridge; **not yet connected to a real one** |
| Lockout chip (front-loaders only) | [avrciczz](https://github.com/krikzz/avrciczz) answers a model of the console's chip for all four regions; **no chip programmed** |

No game is included. You supply your own dump of a cartridge you own.

---

## Board renders

| Top | Bottom |
|---|---|
| ![KiCad 3D render of the top side of board revision A](docs/images/board-top.png) | ![KiCad 3D render of the bottom side of board revision A](docs/images/board-bottom.png) |

*KiCad renders of board revision A (100 mm x 65.5 mm, 2 layers, 1.2 mm thick, ENIG, bevelled card edge). These are renders, not photos of built hardware.*

---

## How it works

A powered NES drives its address bus continuously. Letting an ESP32 program the cartridge flash directly would require bus switches to disconnect about 45 lines from the console.

Instead, **the NES's own CPU writes the flash**, driven by a small 6502 loader stored on the cartridge. The ESP32 never touches the console bus; it connects only to the CPLD over six wires (SPI plus two status lines), and because the NES clocks the SPI link bit by bit as the controller, the ESP32's timing is not critical.

```mermaid
flowchart LR
    NES["NES Card Edge"] --> PRG["PRG Flash (U3, 512 KB)"]
    NES --> CHR["CHR Flash (U4, 512 KB)"]
    NES --> CPLD["CPLD (U5, ATF1504AS)"]
    NES --> CIC["Lockout (U6, ATtiny13A)"]
    CPLD -->|"slot select, /OE, /WE"| PRG
    CPLD -->|"slot & CHR banks, /WE"| CHR
    CPLD <-->|"6 wires (SPI, ATTN, READY)"| ESP["ESP32 (U1, Toit)"]
    ESP <-->|"Bluetooth LE"| App["Android App (not written yet)"]
```

### Upload and take-over flow

1. **Receive over Bluetooth:** The ESP32 advertises as `NES-Tetris-XXXX`, receives an iNES (`.nes`) file into its own flash, and verifies its SHA-256 before touching the cartridge.
2. **Take-over without a reset line:** The NES card edge carries no CPU reset pin. Instead, the ESP32 arms its SPI target and raises `ATTN`. Between two CPU cycles, the CPLD switches to flash slot 0 — a sled of `NOP` instructions ending in a 20-byte stub (and vectors pointing to it) — which brings the CPU into the loader in slot 1 within at most 36 ms.
3. **Program from NES RAM:** The ~1.3 KB loader copies itself into the console's 2 KB of RAM (so the program flash can be switched and written), fetches 56-byte chunks over SPI at roughly 6 KB/s, writes PRG flash directly and CHR flash through the PPU (`$2006`/`$2007`), and computes a CRC-16 over each 32 KB bank. Writing a 64 KB image takes roughly half a minute.
4. **Start the game:** The loader records the selected slot in flash, clears RAM (preventing warm-boot data collisions between Tetris and TetrisGYM), leaves loader mode so the game cannot touch slots or flash writes, and jumps through the game's reset vector.

On power-on, the loader boots the last selected slot by itself without waiting for the ESP32 — even if the ESP32 is unprogrammed or missing.

---

## Hardware at a glance

- **Flash (U3, U4):** Two SST39SF040 (512 KB, 5 V parallel flash), giving 16 slots of 32 KB PRG + 32 KB CHR. Slots 0–1 hold the loader and a 4 KB append-only slot selection log (2048 selections per erase); slots 2–15 hold up to 14 game images (numbered 1–14 over Bluetooth).
- **Mapper (U5):** ATF1504AS-10AU44 5 V CPLD (64 macrocells; the design uses 29, with 26 flip-flops). Implements the MMC1 subset used by Tetris and TetrisGYM, and as far as I know by Dr. Mario (not checked; fixed 32 KB PRG, 4 KB / 8 KB CHR banking, all four mirroring modes, shift-register reset, and consecutive-write ignore), plus loader-mode registers at `$6000-$7FFF` and `$E000`.
- **MCU (U1):** ESP32-WROOM-32E (any ESP32-WROOM-32 fits), supplied through a 1 ohm / 100 uF filter and AP2115M-3.3 regulator (U2) to keep radio current spikes off the console's 5 V rail.
- **Lockout (U6):** Optional ATtiny13A for [avrciczz](https://github.com/krikzz/avrciczz) on front-loaders; leave unpopulated for top-loaders (first target: NTSC top-loader).
- **First-loader bring-up:** Because a blank cartridge has no loader, the initial loader image is written either in a PLCC-32 programmer before soldering or on the bench (out of the console) using four 74HCT595 shift registers enabled by solder jumper `JP1`.
- **Expansion hooks:** `J3` for 5 V JTAG programming of the CPLD (the ESP32 is wired to the same port and can program the CPLD itself), `J2` for serial/bench power, and `J4` carrying I2C for a future display.

Full component list: [hardware/bom.csv](hardware/bom.csv).

---

## Verification status and open work

### What is verified in simulation

- **Loader (`loader/sim`):** Commands and refusals, full image writes across PRG and CHR flash, booting without the ESP32, a floating `READY` line, slot persistence across power cycles, record-sector rollover, flash write failure, and 300 random-moment take-overs (150 on a stand-in game avoiding `$FFD0-$FFF9` with 0 retries; 150 on one spending four-fifths of its time there with 13 retries and 0 failures), and 80 power cuts and Resets in the middle of a write (nothing lost).
- **CPLD (`hardware/cpld`):** Directed Verilog test bench plus a ~1 million CPU cycle bus trace replay from the loader simulation with 0 register mismatches against the Python model, for the source and for the fuse map read back.
- **Firmware (`firmware/tests`):** Host tests against a model of the loader and flash chips.
- **On GitHub:** these tests run after every push ([cartridge.yml](.github/workflows/cartridge.yml)).
- **PCB (`hardware`):** Generated KiCad schematic and board pass ERC/DRC with 0 errors and 0 unconnected nets.

### Open work before ordering boards

See [docs/design.md](docs/design.md#open-work) for the complete list. The main blockers before fabrication and tournament use are:

- **Program a CPLD:** the JTAG file `hardware/cpld/mapper.svf` exists and the ESP32 firmware can play it, but only a model of the chip has seen it.
- **Emulate the loader with real ROMs** in an NES emulator that models real CPU/PPU timing, rather than the bus-access stand-in in `loader/sim`.
- **Verify CHR flash writes through PPU `$2007`** on real hardware, and verify `/ROMSEL` against `M2` timing.
- **Measure the current:** by the data sheets the cartridge takes about 225 mA from the console, 390 mA at worst ([power budget](docs/design.md#power)).
- **Check mechanical fit:** component heights (ESP32 module and PLCC flash) inside a cartridge shell, and which side of the board faces the label.
- **Minor hardware/software items:** try the [app](app/) (Android and iPhone) against a real cartridge, and the [access code](docs/ble-protocol.md#the-code) on a real ESP32.

---

## Repository layout

| Path | Contents |
|---|---|
| [docs/design.md](docs/design.md) | Main architecture description: memory map, CPLD mapper, loader, take-over simulation, and open work |
| [docs/hardware-explained.md](docs/hardware-explained.md) | Guided explanation of the cartridge hardware, bus signals, CPLD/Verilog mapper, and simulation for software programmers |
| [docs/plan.md](docs/plan.md) | Feasibility study, game requirements, risks, and staged plan (section 4 is superseded by `design.md`) |
| [docs/board-layout.md](docs/board-layout.md) | Why the board is laid out by pcb-maker, compared with the first layout |
| [docs/ble-protocol.md](docs/ble-protocol.md) | Bluetooth Low Energy service, commands, and status format |
| [docs/link-protocol.md](docs/link-protocol.md) | SPI command and report protocol between the ESP32 and the 6502 loader |
| [hardware/](hardware/) | KiCad generator scripts (`gen/`), generated KiCad project (`kicad/`), schematic PDF, and `bom.csv` |
| [hardware/cpld/](hardware/cpld/) | Verilog mapper (`mapper.v`), test bench, pin check, and fitter script |
| [loader/](loader/) | 6502 loader (`loader.s`), build script, Python console/cartridge simulator, and tests |
| [firmware/](firmware/) | Toit program for the ESP32 and host-side tests |
| [app/](app/) | The app for Android and iPhone, with tests and a demo mode |
| [lockout/](lockout/) | Program of the lockout chip for front-loading consoles (third-party, MIT), with a simulated console to test it |

---

## Tools

| For | Needs |
|---|---|
| Schematic and board | KiCad 10; [pcb-maker](https://github.com/floitsch/pcb-maker) is fetched by the script |
| ESP32 program | The Toit SDK named in [firmware/README.md](firmware/README.md) |
| Loader | `cc65`, Python with `py65` |
| Mapper logic, tests | `iverilog` |
| Mapper logic, programming file | `yosys`, `cargo` and [close2/atf15xx-fitter](https://github.com/close2/atf15xx-fitter), see [hardware/cpld/README.md](hardware/cpld/README.md) |
| Lockout chip | `avrdude` and an AVR programmer |

On Arch Linux: `pacman -S iverilog yosys rust avrdude` and, from the AUR, `cc65` and `python-py65`.

---

## License

Copyright 2026 Christian Loitsch

Everything in this repository is licensed under the
[Apache License, Version 2.0](LICENSE), except the lockout chip's program in
[lockout/avrciczz/](lockout/avrciczz/), which is by krikzz and under the MIT licence.
