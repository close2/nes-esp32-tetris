# How the cartridge works

Status: 2026-12-30, board revision A. **Nothing has been built.**

| Part | State |
|---|---|
| Schematic and board | pass KiCad's checks (0 errors, 0 unconnected) |
| ESP32 program (Toit) | compiles; tests pass on a computer |
| Mapper logic for the CPLD (Verilog) | fits the chip with the board's pins; source and the fuse map read back pass the test bench; **no chip programmed** |
| Loader for the NES (6502) | runs in a model of console and cartridge; **not yet on a real or emulated NES** |

This document replaces section 4 of [plan.md](plan.md): the plan had bus switches and an ESP32 that
programs the flash. The design has neither.

## The idea: the NES writes its own cartridge

A powered NES drives the address lines all the time. For the ESP32 to program the flash, about 45 lines
would have to be disconnected from the console with bus switches.

Instead, the console's own CPU does the writing:

```
 NES card edge ---- address, data ----+---- PRG flash (U3) ---- CHR flash (U4)
      |                               |
      +---- M2, R/W, /ROMSEL, PPU ----+---- CPLD (U5): mapper, slot register, link
      |                                        |  6 wires (SPI and two status lines)
      +---- CIC pins ---- ATtiny13A (U6)      ESP32 (U1, Toit) <---- Bluetooth ---- app
      +---- 5 V ---- 1 ohm, 100 uF ---- 3.3 V regulator (U2)
```

- Two slots of the flash hold the **loader**, a small NES program of our own ([loader/](../loader)).
- The ESP32 receives a file over Bluetooth, keeps it in its own flash and checks its SHA-256.
- The ESP32 raises one line (ATTN). The CPLD then shows slot 0 to the console, which ends the game and
  starts the loader (see "Take-over").
- The loader fetches the file from the ESP32 in pieces of 56 bytes, over an SPI link that it clocks bit
  by bit through the CPLD, and writes them to the flash. The CPU bus already reaches the flash, so no
  line has to be disconnected.
- The loader computes a checksum over what it wrote, and then starts the game.

Advantages: no bus switches, the ESP32 never touches the console's bus, and the ESP32's timing does not
matter (the NES is the SPI controller and waits as long as it needs to).

Cost: the logic is in the loader, which is 6502 code, and a new cartridge needs a first loader
(see "The first loader").

## Memory

Two SST39SF040 (512 KB, 5 V), 16 slots each. A slot is 32 KB of program (PRG) and 32 KB of characters
(CHR). The slot number drives address lines A15 to A18 of both chips.

| Flash slot | PRG | CHR |
|---|---|---|
| 0 | NOP instructions and 20 bytes that switch to slot 1 | last 4 KB: the record of the selected slot |
| 1 | the loader | unused |
| 2 to 15 | images 1 to 14 | images 1 to 14 |

The app and the ESP32 program count the images from 1 to 14.
A program of 16 KB and characters of 8 or 16 KB are written repeatedly until the slot is full, as the
console would see them on a board whose chips lack the upper address lines.

The record is a list of pairs (slot, start value of the MMC1 control register). Selecting a slot appends
a pair; the last one counts. After 2048 selections the 4 KB are erased and the list starts again.

## The mapper in the CPLD (ATF1504AS, 64 macrocells)

Source: [hardware/cpld/mapper.v](../hardware/cpld/mapper.v).

For the game it is the subset of the [MMC1](https://www.nesdev.org/wiki/MMC1) that Tetris uses
(and, as far as I know, Dr. Mario; not checked against that game):

- shift register with reset by a write with bit 7 set, and the rule that the second of two writes in
  consecutive CPU cycles is ignored
- control register: mirroring (all four modes) and the 4 KB / 8 KB CHR mode
- two CHR bank registers of 3 bits (32 KB)
- no PRG banking (the program is 32 KB and fixed), no PRG RAM

Added for the cartridge:

| What | How |
|---|---|
| Loader mode | After power-on, and from the moment ATTN rises: slot 0, flash writes off. |
| Slot register | In loader mode the MMC1 register at `$E000` is: bits 0 to 3 slot, bit 4 flash write enable. |
| Link, write | In loader mode a write to `$6000-$7FFF`: bit 0 MOSI, bit 1 /CS, bit 7 SCK, bit 2 "run" (leaves loader mode). |
| Link, read | In loader mode a read of `$6000-$7FFF`: bit 7 is READY while /CS is high, MISO while it is low. |
| PRG flash | /OE = /ROMSEL low and R/W high. /WE = write enable, M2 high, /ROMSEL low and R/W low. A write so ends with M2, while the CPU still holds the data; /ROMSEL follows only some 20 ns later. |
| CHR flash | /WE = write enable and PPU /WR. |
| Spare line to the ESP32 | high while a game runs |

Outside loader mode none of the additions exist: a game cannot change the slot or write the flash.

[close2/atf15xx-fitter](https://github.com/close2/atf15xx-fitter) places it with every signal on the
pin the board gives it: 29 of the 64 macrocells, 26 flip-flops. See [hardware/cpld/](../hardware/cpld).

## The loader

Source: [loader/loader.s](../loader/loader.s). About 1.3 KB of code.

- It runs from the console's 2 KB of RAM. It has to: it switches slots and writes the flash, and both
  take the program flash away from under the CPU.
- It writes the PRG flash directly, and the CHR flash through the PPU (`$2006`, `$2007`), with the
  picture off. The CHR flash wants its commands at addresses `$5555` and `$2AAA`; the loader reaches
  them by switching the mapper's CHR banks.
- It has no text output. A blue screen means: the loader waits for the ESP32.
- After power-on it starts the selected slot by itself, without waiting for the ESP32, also if the
  ESP32 is missing or has no program.
- Before it starts a game it clears the RAM, except 57 bytes at the bottom of the stack page that do
  the last step. Tetris and TetrisGYM keep a "was already running" marker in RAM and would otherwise
  trust the other game's data.

## Take-over

The card edge has no reset line for the CPU. But the cartridge decides what the CPU reads:

1. The ESP32 offers the first command and raises ATTN. The CPLD switches to slot 0 between two CPU
   cycles.
2. Slot 0 is NOP instructions from `$8000` to `$FFE5`, and all three vectors point at the 20 bytes
   behind them. So wherever the game was, the CPU arrives there, after at most 37 ms.
3. Those 20 bytes switch to slot 1, which has the same bytes at the same place, and jump to the loader.
4. The loader switches NMI, picture and sound off, clears the RAM, copies itself there and answers.
5. START: the loader sets the slot and the MMC1 control value, sets the "run" bit and jumps through
   the game's reset vector.

The weak point is step 2 if the game is executing its own code at `$FFE6-$FFF9` in that moment: it may
enter the 20 bytes in the middle and end in the wrong slot. The ESP32 notices that no loader answers
and asks again, up to three times; the second request finds the CPU somewhere else.

Simulated, 150 take-overs at random moments each:

| Stand-in game | At the first request | After a retry | Failed |
|---|---|---|---|
| never executes at `$FFD0-$FFF9` | 150 | 0 | 0 |
| spends four fifths of its time there | 137 | 13 | 0 |

The simulation works with whole bus accesses, not with the CPU's exact cycles, and the game is a
stand-in. An emulator run with the real ROMs is still needed.

The cartridge does not see the Reset button: during a game, Reset restarts that game. Once the ESP32
has asked for the loader, Reset leads there too, since slot 0 has the vectors of the loader. So if no
loader answers, pressing Reset and sending the command again helps. Switching the console off and on
always goes through the loader.

The ESP32 also checks the way back: after START it looks at the line that says a game runs. If that
stays low for half a second, it sends START again, up to three times.

### If something interrupts a write

An image is taken out of the record of the selected slot before its first sector is erased, and the
description that the ESP32 keeps goes in the same moment. So a half-written image is never started: if it
was the selected one, the console stays in the loader until another one is selected or sent.

Simulated with 40 interruptions each at random moments of a write:

| Interruption | Next upload works at once | Works after pressing Reset | Lost |
|---|---|---|---|
| console switched off and on | 40 | 0 | 0 |
| Reset pressed | 35 | 5 | 0 |

The loader and the other image were undamaged every time. The 5 are Resets while the flash was busy:
the CPU then reads the chip's status instead of the program and gets lost.

## The link

See [link-protocol.md](link-protocol.md). Level shifting: the five CPLD outputs (5 V: SPI clock, data and
select, JTAG data, and the line that says a game runs) reach the ESP32 through 470 ohm / 1 k dividers; ESP32 outputs (3.3 V) go straight to CPLD inputs, which accept TTL levels.

Speed: one bit costs the NES about 35 CPU cycles, so about 6 KB/s. Writing a 64 KB image takes about
half a minute including erasing (25 ms per 4 KB sector) and the checksums (1.5 s per chip).

## The first loader

A new cartridge has no loader, and without a loader the console cannot write one. Options:

1. Program U3 in a chip programmer before soldering (PLCC-32 adapter) with `loader/build/loader.bin`.
2. On the bench, with the cartridge **out of the console**: four 74HCT595 shift registers imitate the
   CPU's write cycles. Their outputs are off unless solder jumper JP1 is closed **and** the ESP32
   drives PROG_EN. The loader file goes to "slot 0" over Bluetooth like any image.
   Leave JP1 open on cartridges that are handed out. The shift registers cannot read, so whether the
   loader arrived shows when the cartridge goes into a console. But the ESP32 can see M2 and the line
   that says a game runs. So it reports if JP1 is open, if the mapper chip is not programmed, and if
   the mapper is in game mode (then the supply has to be switched off and on).

The loader refuses to erase or write its own two slots, so an update of the loader also goes through
the bench.

The CPLD is programmed through its JTAG port, see [hardware/cpld/](../hardware/cpld). The ESP32 is
wired to that port through 1 k resistors and plays the programming file itself
(`firmware/src/jtag.toit`): `hardware/cpld/mapper.svf` goes to "slot 255" over Bluetooth like an image,
so a JTAG adapter is not needed. That takes about half a minute; the mapper's pins are off meanwhile, so
a running game stops and the console needs its Reset button afterwards. An adapter (5 V) fits J3 as
well. The program is tested against a model of the chip's port, not against a chip.

## Power

5 V from the console, 1 ohm and 100 uF in front of the 3.3 V regulator, another 100 uF behind it: the
current steps of the radio are not to reach the console's 5 V rail. On the bench, 5 V comes from the
serial adapter through a diode.

What the cartridge takes from 5 V. The regulator is linear, so a current at 3.3 V counts as it is:

| Part | Expected | Upper end | Source |
|---|---|---|---|
| CPLD ATF1504AS-10 (industrial) | 100 mA | 130 mA | data sheet: chart at 25 °C; "typical" in the table. It gives no maximum. |
| 2 x SST39SF040 | 20 mA | 50 mA (60 mA while writing one) | data sheet: 10 mA typical, 25 mA maximum for reading, 35 mA for writing |
| ESP32, Bluetooth on | 100 mA | 190 mA for a moment | estimate: receiving takes 112 mA; for sending over Bluetooth the module's data sheet has no figure, 187 mA is that of the ESP32-S3 |
| The rest | 5 mA | 10 mA | estimate |
| **Sum** | **about 225 mA** | **about 390 mA** | |

I found no official limit for a cartridge. [NESdev](https://nesdev.nes.science/f9/t15841.xhtml) informally
leaves about 600 mA, and measured consoles take
[around 350 mA](https://archive.nes.science/nesdev-forums/f9/t9531.xhtml) with ordinary games. So it should
fit, but it heats the console's regulator more than an ordinary cartridge does. **Measure this on the
prototype**: current, 5 V during a radio burst, temperature of the regulator after an hour.

The CPLD is nearly half of it. Two ways to save there, neither taken now:

- *Its reduced-power mode* saves between 25 mA (table) and 60 mA (chart) if all macrocells use it, and makes
  each of them 11 ns slower. The CPU side has room for that. The CHR flash may not: its /WE would end
  21 ns instead of 10 ns after the PPU's /WR, and the PPU sends addresses over the same lines as
  data. The fitter can only switch the mode for all used macrocells together.
- *The low-power version ATF1504ASL-25* takes next to nothing while nothing changes, but the same chart
  shows about 100 mA at 5 MHz. A console never rests, so there is little to gain, and it is slower.

Switching Bluetooth off while a game runs would save more.

## Lockout chip

Front-loaders need an answer from a lockout chip. U6 is an ATtiny13A for
[avrciczz](https://github.com/krikzz/avrciczz) (all regions). Top-loaders do not need it; leave it out.
The program, a script that writes it, and a test against a model of the console's chip are in
[lockout/](../lockout). No chip has been programmed.

## Trust

Deferred until a prototype works. Hooks on the board: the ESP32 can read back every byte through the
loader and compute the SHA-256 of the original file (`verify`), and J4 carries I2C for a display.
An independent chip that hashes what was written would connect to the same bus.

## Open work

| What | Why it matters |
|---|---|
| Program a chip with `hardware/cpld/mapper.svf` | The fitting is done, the JTAG file is made and the ESP32 can play it, but all of that has only met a model of the chip. |
| Run the loader in an NES emulator, with the mapper added to it, and the real ROMs | The model in `loader/sim` is mine; an emulator has the real PPU and CPU timing. |
| Does a real PPU write the CHR flash through `$2007`? | CHR RAM cartridges are written this way, so the write pulse exists; with flash I have not seen it proven. If not, the board needs a second way to the CHR flash. The critical moment is the end of the write: the CPLD passes /WR on up to 10 ns late, and the data have to stay that long. |
| Timing of /ROMSEL against M2 | The mapper relies on /ROMSEL still showing the address when M2 falls, as MMC1 replacements do. |
| Component height inside a cartridge shell | The ESP32 module and the PLCC chips are tall. Not checked against a shell. |
| Which side of the board faces the label | Taken from the NESdev pin numbering; check against a real cartridge before ordering. |
| The [app](../app) with a real cartridge | It has only met a model of the firmware. |
| Signed answers | The app proves that it knows the code of the cartridge ([ble-protocol.md](ble-protocol.md#the-code)); the cartridge does not prove anything to the app yet. |
