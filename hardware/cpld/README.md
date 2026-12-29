# Mapper logic for the CPLD (U5, ATF1504AS-10AU44)

| File | What |
|---|---|
| `mapper.v` | the logic, with the pin assignment at its end |
| `mapper_tb.v` | test bench |
| `check_pins.py` | compares ports and pins with the board (`../gen/design.py`) |
| `test.sh` | runs both; needs iverilog |
| `fit.sh` | makes the programming file; **not run yet** |

## Tests

```
./test.sh                                  # directed tests
./test.sh ../../loader/build/mapper.trace  # and a replay, after ../../loader/test.sh --trace
```

The replay takes about a million CPU cycles that the real loader made in its simulation, and compares
every register of `mapper.v` with the Python model after each one. State on 2026-12-29: 0 differences.

## From Verilog to the chip

Not done yet. The route I know of:

1. Synthesis with yosys and fitting with Atmel's `fit1504.exe` under wine, using the scripts of
   [hoglet67/atf15xx_yosys](https://github.com/hoglet67/atf15xx_yosys). Its README says how to get the
   fitter out of Microchip's ProChip Designer download. `fit.sh` calls those scripts.
2. Read `build/mapper.fit`. It must place every signal on the pin that `mapper.v` asks for. If it
   cannot, the board has to change, so do this before ordering boards.
3. The result is `mapper.jed`. Turning it into something a JTAG adapter can play (SVF) is possible with
   Microchip's ATMISP or with the tools of
   [whitequark/prjbureau](https://github.com/whitequark/prjbureau). I have used neither.
4. Program through J3 (5 V JTAG).
