# Mapper logic for the CPLD (U5, ATF1504AS-10AU44)

| File | What |
|---|---|
| `mapper.v` | the logic, with the pin assignment at its end |
| `mapper.jed` | the fuse map made from it |
| `mapper.svf` | the same fuses as steps for a JTAG port |
| `mapper.fit` | the fitter's report: pins, macrocells, timing |
| `fit.sh` | makes these three and tests them |
| `mapper_tb.v` | test bench |
| `test.sh` | runs the tests; needs iverilog |
| `jed2v.py` | turns a fuse map back into Verilog, to test what the chip will really do |
| `check_pins.py` | compares ports and pins with the board (`../gen/design.py`) |

## State (2026-12-30)

- Made with atf15xx-fitter v1.0.0. The logic fits the chip with every signal on the pin the board
  gives it: 29 of 64 macrocells, 26 flip-flops, 31 of 32 I/O pins.
- `mapper.v` and the fuse map read back both pass the directed tests and the replay.
- No chip has been programmed.

## From Verilog to the chip

1. `ATF15XX_FITTER=/path/to/atf15xx-fitter ./fit.sh`: synthesis with yosys, fitting with
   [close2/atf15xx-fitter](https://github.com/close2/atf15xx-fitter), then the directed tests on the
   result. Needs `yosys`, `cargo` and `iverilog`, and the fitter from v1.0.0 on.
2. Program the chip. The cartridge does that itself: send `mapper.svf` to "slot 255" over Bluetooth
   and the ESP32 plays it into the chip (`../../firmware/src/jtag.toit`). Or use a 5 V JTAG adapter on
   J3, for example with openocd's `svf` command. Neither has met a real chip.

## Tests

```
./test.sh                                                     # directed tests of mapper.v
./test.sh ../../loader/build/mapper.trace                     # replay, after ../../loader/test.sh --trace
./test.sh --gate mapper.jed                                   # the same two for the fuse map
./test.sh --gate mapper.jed ../../loader/build/mapper.trace   # (these need ATF15XX_FITTER)
```

The replay takes the CPU cycles (about 850 000) that the real loader made in its simulation, and
compares the pins after each one with what the Python model of the mapper says.

`jed2v.py` reads only the fuses, not what the fitter meant to do. What each fuse does it takes from
the database in the fitter's checkout, which comes from
[Project Bureau](https://github.com/whitequark/prjbureau). An error in that database would be in the
fitter and in the test alike. Two things speak against one: a fuse map made by Atmel's own fitter also
gives the right logic when read this way, and it does so with the four options of macrocell 46
(`prg_oe_n`) that Project Bureau does not have and our fitter's database adds.

The model has rough delays (10 ns from pin to pin), but the test bench is not a timing analysis: it
uses one set of bus timings that I chose (see `cycle` in `mapper_tb.v`).

## The value at power-on

The mapper has to start with all registers at 0: in the loader, on slot 0. In this chip one fuse
decides both whether a flip-flop's input is inverted and with which value it starts, so the value
depends on how the fitter builds the register.

- atf15xx-fitter takes the value from `mapper.v` since v1.0.0: with other values written there, the
  fuse map read back starts with those. Older versions ignore it.
- Atmel's `fit1504.exe` does not. A fuse map made with it had `run` and the four slot bits starting at
  1. The cartridge would have come up in game mode on slot 15, not in the loader. The Verilog model
  that fitter writes does not say how registers start, and the test had assumed 0.

The test bench checks every register's starting value, and `fit.sh` does not replace the files if that
fails.
