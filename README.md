# nes-esp32-tetris

A cheap NES cartridge for Tetris tournaments. It holds up to 14 game images
(unmodified, tournament, training ...) in flash memory, and an ESP32 on the
cartridge receives new images over Bluetooth and selects which one runs.

**Status: design stage. Everything is tested in simulation only; nothing has been built.**

* [docs/plan.md](docs/plan.md): feasibility study and risks
* [docs/design.md](docs/design.md): how the cartridge works
* [hardware/](hardware/): generated KiCad schematic and board, and the logic for the CPLD
* [loader/](loader/): the NES program that writes the flash, and its simulator
* [firmware/](firmware/): the Toit program for the ESP32

## Tools

| For | Needs |
|---|---|
| schematic and board | KiCad 10 |
| ESP32 program | the Toit SDK named in [firmware/README.md](firmware/README.md) |
| loader | cc65, Python with py65 |
| mapper logic, tests | iverilog |
| mapper logic, programming file | yosys, wine, and what [hardware/cpld/README.md](hardware/cpld/README.md) lists |
| lockout chip | avrdude and an AVR programmer |

On Arch Linux: `pacman -S iverilog yosys wine avrdude` and, from the AUR, `cc65` and `python-py65`.

No game is included. You supply your own dump of a cartridge you own.

## License

Copyright 2026 Christian Loitsch

Everything in this repository is licensed under the
[Apache License, Version 2.0](LICENSE).
