# NES Tetris tournament cartridge with ESP32: feasibility and plan

Status: 2026-12-29, revision 2. Desk research only, nothing has been built or measured.
Items marked **(verify)** come from general knowledge or an estimate, not from a source I could read.

## 1. Goal

- A cheap cartridge that organisers provide at tournaments. It targets Tetris, and maybe Dr. Mario later.
- An Android app sends an image to the ESP32, which writes it into real flash. The NES runs from that flash.
- Pressing Reset after a change is acceptable, but an automatic restart is preferred.
- Consoles: preferably all. **First target: NTSC top-loader.**
- Cartridges are programmed before a tournament, so radio range in the hall does not matter.
- Later: transparent case and an easy way to prove which image is loaded.

## 2. Verdict

**Feasible, with Toit on the ESP32.** The ESP32 is a gateway and flash programmer. It never serves the
NES bus, because that needs answers within a few hundred nanoseconds and Toit cannot guarantee them.

## 3. What the games need

Checked in the [Tetris disassembly](https://github.com/CelestialAmber/TetrisNESDisasm) and the
[TetrisGYM source](https://github.com/kirjavascript/TetrisGYM).

| | PRG | CHR | Mapper |
|---|---|---|---|
| Original Tetris | 32 KB | 16 KB | MMC1 only |
| TetrisGYM | 32 KB | 16 KB | MMC1 or CNROM, autodetected |
| Dr. Mario **(verify)** | 32 KB | 32 KB | MMC1 |

- MMC1 is [well documented](https://www.nesdev.org/wiki/MMC1), and we reproduce the subset we need:
  shift register, mirroring (including one-screen), CHR banking. PRG is a fixed 32 KB, so no PRG banking.
- Both `inc reset` (a write into ROM that clears the shift register) and MMC1's rule of ignoring
  back-to-back writes must be handled.
- Reserving 32 KB PRG + 32 KB CHR per slot covers Dr. Mario too.

## 4. Architecture

> **Superseded.** The design that followed has no bus switches and a linear regulator instead of a
> buck converter: the NES writes the flash itself,
> run by the loader. See [design.md](design.md). This section and 5.1 are kept as the record of the
> first idea.

```
 NES edge --- address/data --- [bus switches] --- PRG flash + CHR flash (5 V)
    |                                                  ^
    |                                                  | programs while the switches are open
    |                                             shift registers
    |                                                  ^ SPI
    +--- control lines --- CPLD (5 V) <------------ ESP32 (Toit) <--- BLE --- Android app
    |                      MMC1 subset, slot register
    +--- CIC pins --- ATtiny13 (front-loader only)
    +--- 5 V --- filter --- buck converter --- 3.3 V for the ESP32
```

- **Flash:** 2x SST39SF040 (512 KB) gives 16 slots. Slot 0 is our loader, leaving 15 for images.
  The smaller SST39SF010A would give 4 slots, if the price difference matters.
- **Several slots even if only one is used:** an interrupted upload never destroys the working image, and
  switching between stored images needs no flash write.
- **CPLD:** ATF1504AS, native 5 V, 64 macrocells.
- **No separate slot memory:** the CPLD powers up in slot 0. The loader reads the chosen slot number from flash,
  sets it and starts the game. The game therefore starts even if the ESP32 is dead.
- **Bus switches:** see 5.1.

### 4.1 The loader (slot 0)
A small NES program we write ourselves. It does three things:

1. At power-on: start the selected image.
2. On a change: restart the console in software (4.2).
3. During an upload: keep the NES CPU busy in its own RAM while the flash is disconnected.

### 4.2 Restart without a reset line
The cartridge connector carries no CPU reset. The only reset-like pin belongs to the CIC lockout chip, which
top-loaders do not have. But the cartridge decides what the CPU executes, and that is enough:

1. The ESP32 asks for a change. The CPLD switches to slot 0 between two CPU cycles.
2. Slot 0 is filled with NOP instructions leading to the loader code, and its NMI vector points there too.
   Wherever the CPU was inside the game, it ends up in the loader within a few frames.
3. The loader disables video interrupts and sound, clears RAM and copies a tiny routine into RAM.
4. That routine selects the new slot and jumps through the new image's reset vector.

This needs no change to the original ROM and should work on every console model. Clearing RAM also avoids
corrupted high scores: both games keep a warm-boot marker in RAM (`$0750` and `$075B`) and would otherwise
trust data left by the other one.

It works on paper only. It must be simulated by switching at many random moments. The Reset button or a power
cycle stays as the fallback; a power cycle always goes through the loader.

### 4.3 Upload sequence
1. App sends the image over BLE. The ESP32 stores it in its own flash and checks the hash.
2. CPLD switches to the loader, which parks the CPU in RAM with the screen off.
3. Bus switches open. The ESP32 erases, writes and reads back the target slot.
4. Bus switches close. The loader starts the new image.

With the console off, the same upload works from USB power.

## 5. Problems, most serious first

### 5.1 Two drivers on one bus
The ESP32 can program the flash, but a powered NES drives the address lines **all the time**, even when the
CPU runs from RAM or has crashed. Two chips driving one wire to different levels means wrong addresses, high
currents and possibly damage. Bus switches (a few standard chips, about 45 signals) disconnect the NES
during programming. They must default to "connected" when the ESP32 is off or booting.

### 5.2 Software restart (4.2) is unproven
If it fails, the product still works by switching the console off and on: that always goes through the
loader. (The Reset button does not: the cartridge cannot see it, so it restarts the same game.)

### 5.3 Power and interference
- The ESP32-S3 module peaks at 355 mA at 3.3 V on Wi-Fi, and 187 mA on BLE at 0 dBm (datasheet).
  The board has an ESP32-WROOM-32E, the module in the inventory: 379 mA on Wi-Fi, no figure for Bluetooth.
  The budget of the whole cartridge is in [design.md](design.md#power).
- An informal [NESdev estimate](https://nesdev.nes.science/f9/t15841.xhtml) leaves about 600 mA at 5 V for a cartridge.
- Filtering covers noise conducted through the 5 V line. It does not cover radio energy picked up
  directly by the video circuit. Layout and low transmit power help with that.
- Simplest cure: **radio off while a game runs.** Enable it for a short window after power-on or by a button.
  Not implemented: the firmware advertises all the time.
- USB power must never feed back into the console.

### 5.4 Trust
A referee has to believe what the cartridge shows. A hash on a display proves only what our firmware claims.
A tournament lock (no radio, no writes) and open firmware help. Design this later, but reserve board space.
In a front-loader the cartridge is hidden during play, so also show image name and hash on the TV from the loader.

### 5.5 Parts and mechanics
- Some order codes of the 5 V flash and the CPLD are discontinued. Check exact suffixes and buy spares.
- The ATF1504 toolchain is dated (WinCUPL, or community Yosys flows) **(verify)**.
- The 72-pin edge has a 2.50 mm pitch, not 2.54 mm. PPU A10 and A11 are swapped in order.

### 5.6 Region and copyright
- PAL and NTSC images differ. Label them clearly in the app.
- Never ship Nintendo's ROMs with the app or firmware. Users supply their own dump. The app checks its SHA-1
  and applies BPS patches.

## 6. Toit

BLE, Wi-Fi, SPI, storage and OTA updates are all available in Toit v2.0.0. Programming one Tetris image takes about 200,000
bus writes, so pure Toit may need tens of seconds **(measure)**. If that is too slow, only that loop moves into a
[C service](https://docs.toit.io/tutorials/misc/c-service).

BLE is the first choice for the app: no network setup, and the lowest peak current.

## 7. Plan

**Phase 1: simulation, no hardware**
- MMC1 subset for the CPLD, with a testbench. Check that everything fits into 64 macrocells.
- Loader in 6502 assembly. Simulate the restart at thousands of random moments in original Tetris and TetrisGYM.
- *Go if:* every restart reaches the new image's title screen.

**Phase 2: breakout board on an NTSC top-loader**
- Run one fixed image through the CPLD, then add the restart.
- Measure ESP32 current, 5 V dips and video noise. Measure Toit programming speed.
- *Go if:* the game is stable for hours, there is no visible noise, and restarts are reliable.

**Phase 3: first real board (KiCad)**
- Flash, CPLD, bus switches, ESP32, USB. Footprints for CIC and display, even if unpopulated.
- Toit firmware and a minimal Android app: list slots, upload, select, show hash.
- *Go if:* 100 uploads and 100 switches succeed, and pulling power mid-upload never loses the working image.

**Phase 4: all consoles**
- CIC for front-loaders, PAL consoles and images.

**Phase 5: tournament version**
- Lock mode, display, transparent case, batch programming of many cartridges, Dr. Mario.
- Show it to organisers and run it at a small event.
