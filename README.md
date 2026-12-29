# nes-esp32-tetris

A cheap NES cartridge for Tetris tournaments. It holds up to 15 game images
(unmodified, tournament, training ...) in flash memory, and an ESP32 on the
cartridge receives new images over Bluetooth and selects which one runs.

**Status: design stage. Nothing has been built or tested on a console yet.**

* [docs/plan.md](docs/plan.md): feasibility study and risks
* [docs/design.md](docs/design.md): how the cartridge works
* [hardware/](hardware/): generated KiCad schematic and board
* [firmware/](firmware/): the Toit program for the ESP32

No game is included. You supply your own dump of a cartridge you own.

## License

Copyright 2026 Christian Loitsch

Everything in this repository is licensed under the
[Apache License, Version 2.0](LICENSE).
