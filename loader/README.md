# Loader

The program for the NES that sits in flash slots 0 and 1 of the cartridge. It starts the selected
game when the console is switched on, and it writes the flash chips with what the ESP32 sends.
[../docs/design.md](../docs/design.md) explains why the console does that itself.

| File | What |
|---|---|
| `loader.s`, `loader.cfg` | the loader, for the ca65 assembler |
| `build.sh` | makes `build/loader.bin`: 65536 bytes, slot 0 then slot 1 |
| `sim/nes.py` | a model of console and cartridge: CPU (py65), mapper, both flash chips, the PPU's registers, the ESP32's end of the link |
| `sim/driver.py` | the ESP32's commands, as `firmware/src/cartridge.toit` sends them |
| `sim/toygame.s` | a stand-in for a game |
| `sim/test_loader.py` | the tests |

```
./test.sh           # builds and tests; a few minutes
./test.sh --trace   # also records the bus cycles for ../hardware/cpld/test.sh
```

What the tests cover: commands and their refusals, a whole image in both chips, start, power-on
without the ESP32, a floating READY line, a second image, selection that survives power-off, the record
sector filling up, a flash chip that fails, 40 power cuts and 40 Resets while an image is written, and 300 take-overs at random moments of the running game.

What they do not cover: the model runs whole instructions, so the mapper sees the bus accesses but not the CPU's dummy cycles; its PPU is only the
register interface; and the game is a stand-in. The loader has not run on an NES or in an NES emulator.

No game is in this folder, and none is needed for the tests.
