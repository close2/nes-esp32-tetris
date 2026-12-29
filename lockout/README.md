# The lockout chip (U6)

A front-loading NES has a chip that holds the console in reset unless a matching chip in the cartridge
answers it. U6, an ATtiny13A, gives that answer. **A top-loader has no such chip: leave U6 out.**

The program is [krikzz/avrciczz](https://github.com/krikzz/avrciczz) (revision 259adce), unchanged, under the
MIT licence in `avrciczz/LICENSE`. Everything else here is part of this project.

| File | What |
|---|---|
| `avrciczz/` | the program: source, binary, licence |
| `region-ntsc.hex` | the chip's EEPROM: start with the American region |
| `flash.sh` | writes program, EEPROM and fuses with avrdude |
| `test.sh` | the tests below |
| `sim/avr.py` | a simulator of the ATtiny13A that counts clocks |
| `sim/lock.py` | a model of the chip in the console |

## State (2026-12-29)

**No chip has been programmed and no console has been asked.** In simulation, the published binary answers
consoles of all four regions correctly, for each of the 16 random numbers a console can start with, and
at each of the 3 ways the chip's waiting loop can meet the reset signal.

The model of the console's chip is written from the public analysis of that chip, and the numbers of the
four regions were compared with those of an independent clone
([CIC16F](https://github.com/db-electronics/CIC16F)). Both agree with avrciczz. One thing has no second
source: avrciczz begins a little later for the 3197 (UK, Italy, Australia), and the model just follows it.

## Regions

The chip remembers a region. If the console does not accept it, the chip tries the next one at a later
press of Reset, and keeps what works. With `region-ntsc.hex` an American console accepts it at once; the
others need 4 to 6 presses the first time (in the simulation).

## Writing the chip

The easiest way is before soldering, in an SOIC-8 clip or adapter. On the board, all signals can be reached,
with the cartridge **out of the console**:

| Programmer | Chip pin | On the board |
|---|---|---|
| RESET | 1 | TP1 |
| MOSI | 5 | card edge 35 |
| MISO | 6 | card edge 34 |
| SCK | 7 | card edge 70 |
| 5 V | 8 | card edge 36 |
| GND | 4 | card edge 1 or 72 |

```
./flash.sh usbasp
```

Afterwards the chip runs from the console's 4 MHz clock. To write it again, a programmer needs a clock of
1 to 4 MHz at card edge 71 (chip pin 2).
