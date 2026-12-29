# Mapper logic for the CPLD (U5, ATF1504AS-10AU44)

| File | What |
|---|---|
| `mapper.v` | the logic, with the pin assignment at its end |
| `mapper.jed` | the programming file made from it |
| `mapper.fit` | the fitter's report: pins, macrocells, equations |
| `mapper_tb.v` | test bench |
| `check_pins.py` | compares ports and pins with the board (`../gen/design.py`) |
| `test.sh` | runs the tests; needs iverilog |
| `fit.sh` | makes `mapper.jed` and `mapper.fit` |
| `svf.sh`, `mapper.svf` | the JTAG file made from `mapper.jed` |
| `gate_prims.v`, `gate_fix.sed` | what a simulator needs to run the fitter's model of the chip |

## State (2026-12-29)

- The logic fits the chip with every signal on the pin the board gives it: 36 of 64 macrocells,
  26 flip-flops, 31 of 32 I/O pins.
- `mapper.v` and the fitter's model of the programmed chip both pass the directed tests and the replay.
- No chip has been programmed.

## Tests

```
./test.sh                                          # directed tests of mapper.v
./test.sh ../../loader/build/mapper.trace          # replay, after ../../loader/test.sh --trace
./test.sh --gate                                   # the same two for the fitted chip,
./test.sh --gate ../../loader/build/mapper.trace   # after ./fit.sh
```

The replay takes the CPU cycles (about 850 000) that the real loader made in its simulation, and
compares the pins after each one with what the Python model of the mapper says.

The fitter's model has the chip's output delays, but the test bench is not a timing analysis: it uses
one set of bus timings that I chose (see `cycle` in `mapper_tb.v`).

## From Verilog to the chip

1. `./fit.sh`: synthesis with yosys, fitting with Atmel's `fit1504.exe` under wine, both through the
   scripts of [hoglet67/atf15xx_yosys](https://github.com/hoglet67/atf15xx_yosys). Its README says
   how to get the fitter out of Microchip's ProChip Designer download. (`innoextract` unpacks that
   installer without running it; the fitter is in `app/Prochip/pldfit`.)
2. `./svf.sh`: turns `mapper.jed` into `mapper.svf`, the file a JTAG adapter plays, with the tools of
   [whitequark/prjbureau](https://github.com/whitequark/prjbureau), and checks that the result
   converts back to the same fuses. **Never played into a chip.**
3. Program the chip. The cartridge does that itself: send `mapper.svf` to "slot 255" over Bluetooth
   and the ESP32 plays it into the chip (`../../firmware/src/jtag.toit`). Or use a 5 V JTAG adapter on
   J3, for example with openocd's `svf` command. Neither has met a real chip.
