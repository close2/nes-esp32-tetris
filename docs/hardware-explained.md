<!-- Copyright 2026 Christian Loitsch -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Hardware Explained: From Bus Signals to CPLD Logic

This page explains how the NES tournament cartridge works at the level of signals, chips, and digital logic. It is written for a software programmer — someone comfortable with Java, C#, Python, or similar, who has basic electronics knowledge and has heard of a CPLD without ever using one.

> [!IMPORTANT]
> **Project status (board revision A): nothing has been built.**
> Everything described here has been checked in simulation and CAD checks only. The schematic and board pass KiCad's ERC and DRC checks, the Verilog mapper passes its test bench and a trace replay of nearly a million CPU cycles, the fitter accepts the logic for the chip with the board's pin assignment, and the 6502 loader runs in a Python model of the console. **No chip has been programmed**, and the loader has **not yet run on a real or emulated NES**. Nothing on this page describes measured behaviour of real hardware.

## The big picture

The cartridge stores up to 14 NES game images (sized for Tetris, TetrisGYM, and Dr. Mario) in two 5 V parallel flash chips. An ESP32 module receives `.nes` images over Bluetooth Low Energy, verifies their SHA-256 hash, and tells the cartridge which image to run.

The catch is that the ESP32 **never connects to the NES bus**. Instead, a small programmable logic chip — a **CPLD** (`ATF1504AS`) — sits between the NES, the flash chips, and the ESP32. When a new image arrives, the CPLD switches the NES into a tiny 6502 **loader** program stored in the cartridge's own flash. The NES's own CPU then fetches the image from the ESP32 over a slow 6-wire link through the CPLD and programs its own flash chips.

```mermaid
flowchart LR
    subgraph Console["NES Console"]
        CPU["6502 CPU"]
        PPU["PPU (Video)"]
    end

    subgraph Cart["Cartridge (Board Rev A)"]
        PRG["U3: PRG Flash<br/>SST39SF040 (512 KB, 5 V)"]
        CHR["U4: CHR Flash<br/>SST39SF040 (512 KB, 5 V)"]
        CPLD["U5: CPLD Mapper<br/>ATF1504AS (5 V, 64 macrocells)"]
        CIC["U6: Lockout (optional)<br/>ATtiny13A (5 V)"]
        REG["R1 + 100 uF + U2<br/>5 V -> 3.3 V LDO"]
        ESP["U1: ESP32-WROOM-32E<br/>(3.3 V, Toit firmware)"]
        SR["U7-U10: 4x 74HCT595<br/>Bench writer (off via JP1)"]
    end

    CPU -- "A0-A14, D0-D7, /ROMSEL" --> PRG
    CPU -- "M2, /ROMSEL, R/W,<br/>A13-A14, D0-D2, D7" --> CPLD
    PPU -- "A0-A11, D0-D7, /RD, A13" --> CHR
    PPU -- "A10-A12, /WR, CIRAM_A10" --> CPLD
    CPLD -- "SLOT0-3, /OE, /WE" --> PRG
    CPLD -- "SLOT0-3, CHR_A12-14, /WE" --> CHR
    CPLD <-- "SPI + READY, ATTN, AUX<br/>(resistor level shifting)" --> ESP
    Console -- "+5 V" --> REG --> ESP
    Console <-- "CIC pins" --> CIC
    ESP -. "bench only (JP1 closed)" .-> SR -.-> PRG
```

To understand *why* it is built this way — and how a ~175-line Verilog file replaces a custom Nintendo chip — it helps to start from the edge connector and work inward.

---

## 1. The cartridge as memory-mapped I/O with no operating system

If you are used to modern computers, "plugging in storage" means USB, NVMe, or an SD card: a packet protocol mediated by a controller, DMA, and an operating system driver. An NES cartridge is nothing like that.

Plugging a cartridge into an NES literally extends the console's motherboard. The cartridge connector (`J1`, 72 gold-plated edge contacts) exposes the raw address, data, and control wires of two separate processors inside the console. There is no operating system, no bus arbiter, and no "please wait" handshake. On every clock cycle, the console puts an address on the wires and expects the right byte back before the cycle ends.

The closest software analogy is passing an object directly into a CPU's memory space, where every `read(address)` or `write(address, value)` is a hardwired electrical event. The analogy breaks in one crucial way: in software, a method can take as long as it needs before returning. On the NES bus, there is no return statement — the CPU samples the data wires at a fixed point in the clock cycle whether the cartridge is ready or not.

### What the NES puts on the 72-pin card edge

From `hardware/gen/design.py`, the cartridge connects to four groups of signals on `J1`:

| Group | Signals on `J1` | Direction (from console) | Purpose |
|---|---|---|---|
| **CPU bus** | `CPU_A0`–`CPU_A14` | Out | 15-bit address (32 KB window inside `$8000-$FFFF`, or `$0000-$7FFF`) |
| | `CPU_D0`–`CPU_D7` | Bidirectional | 8-bit data byte being read or written |
| | `CPU_RW` | Out | `1` (high) = CPU reads; `0` (low) = CPU writes |
| | `M2` | Out | CPU bus clock phase; high during the active half of each cycle |
| | `/ROMSEL` (`ROMSEL_N`) | Out | Active-low chip select: low when `M2` is high **and** `CPU_A15` is `1` (`$8000-$FFFF`) |
| **PPU bus** | `PPU_A0`–`PPU_A13`, `PPU_/A13` | Out | 14-bit video address (`$0000-$1FFF` pattern tables, `$2000-$3FFF` screen/palettes) |
| | `PPU_D0`–`PPU_D7` | Bidirectional | 8-bit tile/character graphics data |
| | `PPU_/RD`, `PPU_/WR` | Out | Active-low video read and write strobes |
| | `CIRAM_A10`, `CIRAM_/CE` | In (to console) | Controls the console's built-in 2 KB screen layout RAM (nametables) |
| **Lockout** | `CIC_CLK`, `CIC_RST`, `CIC_TO_PAK`, `CIC_TO_MB` | Both | Region/lockout handshake for front-loading consoles (`U6`, optional) |
| **Power** | `+5V`, `GND` | Out | 5 V power supply from the console |

Two conventions in that table show up everywhere in hardware:

- **Active-low signals** are written with a leading slash (`/ROMSEL`, `/WE`, `/CS`) in prose or a trailing `_n` / `_N` (`romsel_n`, `prg_we_n`) in code. "Active-low" simply means `0` (0 V) is the *on* state and `1` (5 V) is the *off* state. When `/ROMSEL` is low, the CPU is addressing cartridge ROM.
- **Two completely independent buses:** The CPU and the PPU (Picture Processing Unit) do not share address or data pins on the cartridge edge. The CPU fetches game instructions from one memory chip (**PRG**, program memory), while the PPU simultaneously fetches tile graphics from a completely separate memory chip (**CHR**, character memory). On this board, `CIRAM_/CE` (pin 57) is wired straight to `PPU_/A13` (pin 58): whenever `PPU_A13` is `0` (`$0000-$1FFF`), the cartridge's CHR flash is selected; whenever `PPU_A13` is `1` (`$2000-$3FFF`), `PPU_/A13` is `0` and the console's own internal nametable RAM is selected instead.

Notice what is **not** on the card edge: **there is no CPU reset line.** The `CIC_RST` pin only belongs to the front-loader's lockout chip (top-loaders do not even have a CIC). Pressing the console's Reset button resets the CPU without notifying the cartridge at all — a constraint that shapes the entire take-over mechanism in Section 7.

### The timing scale — and why an ESP32 cannot answer the bus

An NTSC NES CPU runs at roughly 1.79 MHz, so a single bus cycle lasts roughly **560 nanoseconds** (0.00056 milliseconds). Here is how `hardware/cpld/mapper_tb.v` models one CPU cycle:

```text
Time (ns):  0                  280 300                500  540 560
            |                   |   |                  |    |   |
M2:         ____________________/^^^^^^^^^^^^^^^^^^^^^^^^^^^\____
/ROMSEL:    ^^^^^^^^^^^^^^^^^^^^^^^^\___________________________/  (lags M2 by ~20 ns)
Address:    ======< settles >====================================
Data:       --------------------[=== valid read/write window ===]
                                                       ^
                                                sampled / latched
                                                around M2 falling
```

When `M2` rises, the console's internal decoder takes roughly 20 ns to pull `/ROMSEL` low if the address is in `$8000-$FFFF`. From that moment, the cartridge has only **a few hundred nanoseconds** to put the requested byte onto `CPU_D0`–`CPU_D7` before `M2` falls and the CPU latches the data.

Now compare that with the ESP32 running Toit:

- A single interrupt handler, task switch, garbage collection pause, or Bluetooth radio event takes anywhere from microseconds to milliseconds — **thousands of times longer** than a 560 ns bus cycle.
- Even bare-metal C on a fast microcontroller struggles to emulate parallel memory reliably while running a radio stack, because missing *one* cycle by 50 ns feeds a corrupt opcode to the 6502 and crashes the game.

There is a second problem, documented in `docs/design.md` and `docs/plan.md`: **a powered NES drives its address lines all the time**, even while the CPU runs from internal RAM. If you wired the ESP32 directly to the flash chips to program them, two chips (the NES and the ESP32) would fight over the same wires — causing wrong addresses, short-circuit currents, and possible damage. Isolating the NES would require bus-switch chips across roughly 45 lines.

So the design keeps the ESP32 completely off the NES bus. Real parallel flash chips answer the NES in tens of nanoseconds, a CPLD handles the address decoding and mapper logic in nanoseconds, and the NES CPU itself does the flash programming.

---

## 2. Parallel flash chips: the simplest possible memory device

The cartridge uses two `SST39SF040` chips (`U3` for PRG, `U4` for CHR): 5 V parallel NOR flash, 512 KB each, in PLCC-32 packages, with a **70 ns** read access time (encoded in the part number `SST39SF040-70-4C-NHE`).

### Reading: address in, data out

For reads, a parallel flash chip is about as simple as digital hardware gets:

- **19 address pins (`A0`–`A18`)**: 2¹⁹ = 524,288 bytes (512 KB).
- **8 data pins (`D0`–`D7`)**: the byte at that address.
- **3 control pins**: `/CE` (Chip Enable), `/OE` (Output Enable), and `/WE` (Write Enable, called `PGM` on the KiCad symbol).

Pull `/CE` low and `/OE` low (with `/WE` high), put a 19-bit number on `A0`–`A18`, and within 70 ns the stored byte appears on `D0`–`D7`. No clock, no commands, no protocol. With a ~260 ns `M2`-high window, a 70 ns chip finishes with plenty of margin.

### Turning 512 KB into 16 slots

The NES CPU only drives 15 address lines (`A0`–`A14`), which covers 2¹⁵ = 32 KB. On `U3` (PRG flash), `A0`–`A14` come straight from the NES CPU, while the top four address pins `A15`–`A18` come from four CPLD outputs named `SLOT0`–`SLOT3`. The exact same `SLOT0`–`SLOT3` wires also drive `A15`–`A18` of `U4` (CHR flash).

That slices both 512 KB chips into **16 slots of 32 KB PRG + 32 KB CHR**:

| Flash slot (`SLOT3..0`) | PRG flash (`U3`, 32 KB/slot) | CHR flash (`U4`, 32 KB/slot) |
|---|---|---|
| `0` (`0000`) | `NOP` sled (`$8000-$FFE5`) + 20-byte tail + vectors | Last 4 KB: append-only log of the selected slot |
| `1` (`0001`) | The 6502 loader (~1.3 KB) + matching 20-byte tail | Unused |
| `2`–`15` (`0010`–`1111`) | Game images 1 to 14 | Game images 1 to 14 |

(Over Bluetooth, the app and ESP32 number the game images 1 to 14; internally they live in flash slots 2 to 15. A 16 KB program is written twice so the 32 KB window mirrors it just as the console expects, and 8 or 16 KB of characters are repeated in the same way.)

Think of `SLOT0`–`SLOT3` as the high index of a 2D array `flash[slot][offset]`. Changing four voltage levels on `SLOT0`–`SLOT3` switches the entire game instantaneously.

### Writing: why flash only clears bits, and how command sequences work

Here is where the `byte[]` analogy breaks completely. You cannot write to a NOR flash chip by simply pulling `/WE` low and presenting a byte. Two physical facts get in the way:

1. **Programming can only clear `1` bits to `0` bits.** In `loader/sim/nes.py`, writing a byte to flash is modeled literally as:
   ```python
   self.mem[addr] &= data
   ```
   A freshly erased flash cell stores `1` (so an erased byte reads `$FF`). Programming selectively pulls chosen bits down to `0`. To turn *any* `0` bit back into a `1`, you must erase an entire **4 KB sector** at once back to `$FF`.
2. **Command sequences guard against accidental writes.** The `SST39SF040` contains a tiny internal state machine watching writes to its low 15 address bits (`A0`–`A14`). Ordinary writes are ignored unless you send an exact unlock sequence first:

| Operation | Bus writes to `U3` or `U4` (address on `A14..A0` → data) | Typical duration |
|---|---|---|
| **Program 1 byte** | `$5555` → `$AA`, `$2AAA` → `$55`, `$5555` → `$A0`, `target` → `value` | ~20 µs (~36 NES CPU cycles) |
| **Erase 4 KB sector** | `$5555` → `$AA`, `$2AAA` → `$55`, `$5555` → `$80`, `$5555` → `$AA`, `$2AAA` → `$55`, `sector_addr` → `$30` | ~25 ms (~44,744 NES CPU cycles) |

Because erased bytes are already `$FF`, `loader/loader.s` skips programming any `$FF` byte outright. And while a program or erase operation is in progress, the flash chip is **busy** and stops returning stored memory; instead, reads return status bits (bit 7 is the inverse of the programmed data's bit 7, and bit 6 toggles `0`/`1` on every read). The loader polls until the byte matches (for writes) or until two consecutive reads both return `$FF` (for erases, since a busy chip toggling bit 6 cannot return `$FF` twice in a row).

The "only clears bits" rule also explains how the cartridge remembers which game slot is selected without wearing out the flash. The last 4 KB of slot 0's CHR flash holds an append-only list of 2-byte pairs `(slot, MMC1_control)`. Selecting a game simply appends a new pair into the next `$FF $FF` bytes — no erase needed. On boot, the loader scans until it hits `$FF` and uses the last valid pair. Only after **2,048 selections** (4,096 bytes / 2) does it erase the 4 KB sector and start from the beginning.

---

## 3. Why a mapper exists — and what this one does

A bare NES cartridge without extra logic can show at most 32 KB of PRG and 8 KB of CHR (`PPU_A0`–`PPU_A12`). Original Tetris and TetrisGYM both need 32 KB PRG and **16 KB CHR**; Dr. Mario uses 32 KB PRG and **32 KB CHR** (noted as needing verification in `docs/plan.md`). They also need the ability to change how the console's 2 KB internal screen RAM (nametables) is laid out — vertical mirroring, horizontal mirroring, or single-screen mirroring.

On NES cartridges, an extra chip called a **mapper** solves this by intercepting a handful of upper address lines and replacing them with values from internal registers (**bank switching**).

### How Nintendo's MMC1 works

Tetris uses Nintendo's **MMC1** mapper. Because the NES has no dedicated "configure cartridge" pins, a game configures the MMC1 by **writing to ROM addresses** (`$8000-$FFFF`). Normally, writing to ROM does nothing — ROM cannot be written — so the mapper hijacks those write cycles to load its own configuration registers.

To fit the original MMC1 into a small 24-pin package, Nintendo gave it a **serial interface**: instead of latching a whole byte at once, the game sends a 5-bit register value **one bit at a time** on `CPU_D0` (least-significant bit first), across five consecutive writes to the target address range:

- Bit 7 (`CPU_D7`) = `1`: **reset** the shift register (discard any partial bits).
- Bit 7 (`CPU_D7`) = `0`: shift `CPU_D0` into the 5-bit shift register. On the **5th** write, copy the completed 5-bit value into the register selected by address bits `A14` and `A13`, and reset the shift register:

| CPU write range | `A14:A13` | MMC1 register | What this cartridge implements |
|---|---|---|---|
| `$8000-$9FFF` | `00` | Control | Bit 4: CHR bank mode (`1` = two 4 KB banks, `0` = one 8 KB bank). Bits 1–0: mirroring (`0` one-screen lower, `1` one-screen upper, `2` vertical, `3` horizontal). |
| `$A000-$BFFF` | `01` | CHR bank 0 | Bits 2–0: selects a 4 KB (or 8 KB) bank out of 32 KB for PPU `$0000-$0FFF`. |
| `$C000-$DFFF` | `10` | CHR bank 1 | Bits 2–0: selects a 4 KB bank out of 32 KB for PPU `$1000-$1FFF` (used in 4 KB mode). |
| `$E000-$FFFF` | `11` | PRG bank (MMC1) / **Slot register** (ours) | Ignored in game mode (PRG is a fixed 32 KB). In **loader mode**: bits 3–0 = `slot`, bit 4 = flash write enable (`we`). |

There is one famous MMC1 quirk that Tetris relies on. Tetris resets the mapper using a single 6502 instruction: `inc $FFFF` (increment memory at `$FFFF`). On the 6502, read-modify-write instructions like `inc` perform **two writes in back-to-back CPU cycles** — first writing back the old value (which has bit 7 set, resetting the shift register), then writing the incremented value (`$00`, which would accidentally shift in a `0` bit!). To avoid that, the real MMC1 **ignores the second write whenever the previous CPU cycle was also a write**. Our mapper reproduces that exact rule.

### What our cartridge adds — and hides from games

In **game mode** (`run = 1`), the mapper behaves purely as that MMC1 subset. None of the cartridge-management registers exist: writes to `$E000-$FFFF` do nothing, `$6000-$7FFF` is disconnected, and flash write-enable signals are locked high (disabled). A running game — even a buggy one — cannot switch slots, talk to the ESP32, or corrupt the flash.

In **loader mode** (`run = 0`, active at power-on and after a take-over), the mapper adds:

1. **The slot register** at `$E000-$FFFF` (4-bit slot + 1-bit flash write enable `we`).
2. **The link register** at `$6000-$7FFF`, letting the 6502 bit-bang SPI (`MOSI`, `/CS`, `SCK`, `MISO`), read `READY`, and set the `run` bit to exit loader mode.
3. **Flash write gating**, allowing `PRG_/WE` and `CHR_/WE` to pulse low only while `we = 1`.
4. **Take-over detection**, watching `LINK_ATTN` from the ESP32 to snap back to loader mode and slot 0.

We need custom digital logic that answers in ~10 nanoseconds, runs natively at 5 V, remembers its design when powered off, and fits in a small chip. That is a textbook job for a **CPLD**.

---

## 4. What is a CPLD? A programmer's mental model

A **CPLD** (Complex Programmable Logic Device) is a chip full of uncommitted logic gates and 1-bit memory cells (**flip-flops**), wired together by a programmable interconnect matrix. Instead of compiling code into CPU instructions that run one after another, you describe a **circuit** in a Hardware Description Language (here, **Verilog**), and tools configure the chip's internal switches so that the silicon physically *becomes* that circuit.

This board uses a Microchip/Atmel **`ATF1504AS-10AU44`**: a 5 V, 44-pin chip containing **64 macrocells** with a 10 ns speed grade.

### Combinational logic vs. flip-flops (registers)

Almost every line of Verilog in `mapper.v` describes one of two hardware building blocks:

1. **Combinational logic (`wire`, `assign`)** is pure stateless Boolean math — AND, OR, NOT gates and multiplexers (the ternary `cond ? a : b`). Think of spreadsheet formulas: the moment an input voltage changes, the output voltage changes a few nanoseconds later. There is no clock and no stored state.
   ```verilog
   assign prg_we_n = ~(we & m2 & ~romsel_n & ~cpu_rw);
   ```
   This is not a statement that "runs once". It is a physical 4-input gate wired permanently to the `prg_we_n` pin. Whenever `we` and `m2` are `1`, `romsel_n` is `0`, and `cpu_rw` is `0`, the pin goes low — continuously, all the time.

2. **Registers / flip-flops (`reg`, inside `always @(negedge m2)`)** are 1-bit memory cells. A flip-flop holds its stored `0` or `1` steady no matter how its inputs wiggle — **except** at the exact instant its clock input transitions (here, `negedge m2`, the falling edge of the NES `M2` clock). At that instant, every flip-flop snapshots the value waiting at its input and holds it until the next falling edge.

### "Everything happens at once" — and why `<=` is not `=`

This is the biggest mental shift for a software programmer. In Java or Python, lines execute top to bottom:

```python
self.attn_d = self.attn_s
self.attn_s = attn
```

If you reversed those two lines in Python, `attn_d` would get the *new* value of `attn_s` instead of the old one. In Verilog, inside a clocked block, we use the **non-blocking assignment** operator `<=`:

```verilog
always @(negedge m2) begin
    ...
    attn_d <= attn_s;
    attn_s <= link_attn;
end
```

In hardware, `attn_s` and `attn_d` are two physical flip-flops wired in a chain (`link_attn` → `attn_s` → `attn_d`), both clocked by the same wire `m2`. When `m2` falls, **both flip-flops latch at the exact same instant**. `attn_d` always captures the value `attn_s` held *just before* the clock edge, and `attn_s` captures `link_attn` — regardless of which line you wrote first. Every `assign` and every `always` block in the chip operates in true physical parallelism, on every single cycle.

*(One important Verilog rule: if the **same** register is assigned twice in the same `always` block with `<=`, the **last** matching assignment wins. `mapper.v` uses this intentionally so a take-over overrides any simultaneous register write.)*

Why does `mapper.v` clock everything on `negedge m2` (the **falling** edge of `M2`)? Because on the NES, the CPU's write data on `CPU_D0`–`CPU_D7` is guaranteed stable right at the end of `M2` high, and `/ROMSEL` (derived from `M2` inside the console) lags `M2` by roughly 20 ns — so at the instant `M2` falls, `/ROMSEL` is still showing the address of the cycle that just finished. On the board (`hardware/gen/design.py`), `M2` is wired specifically to pin 37 (`GCLK1`), the CPLD's dedicated global clock input, so that clock edge reaches every flip-flop across the chip together.

### Macrocells, and why "26 flip-flops" matters

Inside an `ATF1504AS`, hardware is packaged into **64 macrocells**. Each macrocell contains:
- A programmable sum-of-products logic array (AND gates feeding OR gates) to compute Boolean expressions.
- **One flip-flop** (which can be used to store a bit of state, or bypassed for purely combinational outputs).
- Optional routing out to an I/O pin (or kept internal as a "buried" state bit).

Because each macrocell has only **one** flip-flop, counting the total bits of `reg` in your Verilog immediately tells you the minimum number of macrocells your state requires. Let's count every `reg` in `hardware/cpld/mapper.v`:

| Register | Width (flip-flops) | Purpose |
|---|---|---|
| `shift_x` | 5 | MMC1 5-bit serial shift register |
| `chr_4k`, `mirror` | 1 + 2 = 3 | MMC1 control register (CHR mode + mirroring) |
| `chr0`, `chr1` | 3 + 3 = 6 | Two 3-bit CHR bank registers (32 KB) |
| `slot` | 4 | Active flash slot (`0`–`15`, drives `SLOT0`–`SLOT3`) |
| `we`, `run` | 1 + 1 = 2 | Flash write enable; game mode (`1`) vs. loader mode (`0`) |
| `sck`, `mosi`, `sel` | 3 | SPI link outputs to the ESP32 |
| `attn_s`, `attn_d` | 2 | Synchronizer and rising-edge detector for `LINK_ATTN` |
| `prev_write` | 1 | Remembers if the previous CPU cycle was a write |
| **Total** | **26 flip-flops** | |

On top of those 26 flip-flops, `mapper.v` has 9 purely combinational outputs (`chr_a12`, `chr_a13`, `chr_a14`, `chr_we_n`, `ciram_a10`, `prg_oe_n`, `prg_we_n`, `link_cs5`, and tri-state `cpu_d7`), so you would expect 35 macrocells. The fitter's report (`hardware/cpld/mapper.fit`) says **29 of 64**: a macrocell can send its logic to the pin and still use its flip-flop for something else, if that something needs only one AND term. The fitter found six such pairs.

That is why "26 flip-flops" is a concrete engineering budget, not trivia:
- Skipping PRG banking and capping CHR banks at 3 bits (32 KB instead of MMC1's full 128 KB) keeps the design well under 64 macrocells.
- Pin count is even tighter: a TQFP-44 chip has 44 pins minus 8 power/ground minus 4 JTAG = 32 signal pins (`4` dedicated inputs + `28` I/Os). `mapper.v` uses **31** of them, leaving just **1 free pin** (pin 44).

### From Verilog to silicon: synthesis, fitting, and JTAG

How does a text file (`mapper.v`) end up inside a plastic 44-pin chip?

```text
  mapper.v  ──► [ yosys ] ──► logic equations ──► [ atf15xx-fitter ] ──► mapper.jed ──► [ SVF + JTAG ] ──► U5 (ATF1504AS)
                (synthesis)                        (fitting)              (fuse map)      (via header J3)
```

1. **Synthesis (`yosys`)**: Translates Verilog into a netlist of Boolean equations and flip-flops — roughly analogous to compiling high-level code into an intermediate representation.
2. **Fitting ([`atf15xx-fitter`](https://github.com/close2/atf15xx-fitter), via `hardware/cpld/fit.sh`)**: The CPLD equivalent of linking + place-and-route. The fitter maps every equation and flip-flop onto specific macrocells and routes signals to the exact physical pins listed in the `//PIN:` comments at the bottom of `mapper.v` (kept in sync with `hardware/gen/design.py` by `check_pins.py`). It outputs a human-readable report (`mapper.fit`), a JEDEC fuse file (`mapper.jed`) and the same fuses as steps for a JTAG port (`mapper.svf`).
   - The fitter has accepted this design: 29 of 64 macrocells, 31 of 32 signal pins, every signal on the pin the board gives it. That matters, because a CPLD's internal wiring is limited and a fitter can refuse a pin assignment that looks perfectly reasonable — which is why one fits *before* ordering boards.
   - Can you trust a compiler's output? Here you can check it: `hardware/cpld/jed2v.py` reads nothing but the fuse map and turns it back into Verilog. The test bench runs against that too, see Section 8.
3. **JTAG programming** (not done yet): `mapper.svf` is a playback file, which a JTAG adapter shifts into the chip over the 4-wire JTAG bus (`TCK`, `TMS`, `TDI`, `TDO`) on header `J3` (5 V). Inside the ATF1504AS, configuration lives in non-volatile EEPROM cells, so the chip keeps its logic with power off and wakes up ready instantly at power-on. (The board also wires the ESP32 to those JTAG pins through 1 kΩ resistors, and the firmware can play the SVF file itself, so no JTAG adapter is needed: `firmware/src/jtag.toit` is a nice small example of what JTAG is at the level of four pins.)

### CPLD vs. Microcontroller vs. FPGA

| | Microcontroller (ESP32) | CPLD (`ATF1504AS`) | FPGA |
|---|---|---|---|
| **How it works** | Executes instructions sequentially in software | Small fixed array of macrocells (tens to hundreds) | Huge fabric of lookup tables (thousands to millions), RAM blocks |
| **Timing** | Microseconds–milliseconds (jitter from RTOS/radio) | Deterministic ~10 ns pin-to-pin | Deterministic nanoseconds |
| **Power-on** | Boots firmware from flash (tens of ms) | Instant-on (internal EEPROM) | Usually loads config from external flash on boot |
| **Voltage** | 3.3 V | Native 5 V available (rare on FPGAs) | Typically 1.0–1.8 V core, 3.3 V I/O max |
| **Best for here** | Bluetooth LE, SHA-256, storage, orchestration | NES bus mapper, slot select, write guard, SPI bridge | Overkill here; needs level shifters on every NES pin |

---

## 5. A guided reading of `mapper.v` (with Python side-by-side)

One of the nicest things about this repository for a programmer is that the CPLD logic exists twice:
- In Verilog: `hardware/cpld/mapper.v` (144 lines of logic, plus pin comments).
- In Python: `class Mapper` in `loader/sim/nes.py` (60 lines), used by the loader simulator and verified cycle-for-cycle against `mapper.v`.

Seeing the same rule in Python and Verilog side by side makes the hardware description click immediately.

### 5.1 Ports and pin discipline

The module header (`hardware/cpld/mapper.v`, lines 20–55) lists every physical signal entering or leaving `U5`:

```verilog
module mapper (
    input  wire m2,
    input  wire romsel_n,       // low: the CPU addresses $8000-$FFFF
    input  wire cpu_rw,         // low: write
    input  wire cpu_a13,
    input  wire cpu_a14,
    input  wire cpu_d0,
    input  wire cpu_d1,
    input  wire cpu_d2,
    inout  wire cpu_d7,
```

Notice what is *missing*: `cpu_a0`–`cpu_a12` and `cpu_d3`–`cpu_d6` do not even connect to the CPLD! The mapper only needs `cpu_a13`, `cpu_a14`, and `romsel_n` to distinguish `$6000-$7FFF`, `$8000-$9FFF`, `$A000-$BFFF`, `$C000-$DFFF`, and `$E000-$FFFF`. And it only needs four data bits (`d0`, `d1`, `d2`, `d7`) for the MMC1 serial input, the link register, and the reset bit. Leaving out those 17 unused bus wires is what makes the design fit into a 44-pin package.

### 5.2 The power-on-zero trick and the serial shift register

When an ATF1504AS powers on, its internal power-on reset clears every flip-flop to `0`. `mapper.v` takes advantage of that so no external reset pin is needed: every register is defined so that all-zeros means the safe startup state — loader mode (`run = 0`), slot 0 (`slot = 0`), flash writes disabled (`we = 0`), and link idle.

Two signals need an idle value of `1` instead of `0`:
1. The MMC1 shift register starts at `5'b10000` (a sentinel `1` in bit 4; after 4 right-shifts it reaches bit 0, telling the mapper the 5th write has arrived).
2. SPI `/CS` (`link_cs5`) must idle **high** (`1`), not low.

Rather than adding special reset circuitry, `mapper.v` simply stores both bits **inverted** in their flip-flops:

```verilog
    // The five bits of a serial write.  A one marks how many have arrived;
    // it is stored inverted in bit 4 so that power-on gives 10000.
    reg  [4:0] shift_x  = 5'b0;
    wire [4:0] shift    = shift_x ^ 5'b10000;
    wire [4:0] value    = {cpu_d0, shift[4:1]};
```

When `shift_x` powers up as `00000`, XORing with `10000` immediately yields `shift = 10000`. Likewise, `sel` powers up as `0` and drives `assign link_cs5 = ~sel;` (`1`, inactive).

Now compare the serial-write logic in Python (`loader/sim/nes.py`, lines 46–62) and Verilog (`hardware/cpld/mapper.v`, lines 76 and 80–96):

**Python (`loader/sim/nes.py`):**
```python
        if not rw and not romsel_n and not self.prev_write:
            if data & 0x80:
                self.shift = 0x10
            elif self.shift & 1:
                value = ((data & 1) << 4) | (self.shift >> 1)
                self.shift = 0x10
                if a == 0:
                    self.control = value & 0x13
                elif a == 1:
                    self.chr0 = value & 7
                elif a == 2:
                    self.chr1 = value & 7
                elif not self.run:
                    self.slot = value & 15
                    self.we = value >> 4
            else:
                self.shift = ((data & 1) << 4) | (self.shift >> 1)
```

**Verilog (`hardware/cpld/mapper.v`):**
```verilog
    wire rom_write  = ~cpu_rw & ~romsel_n;
...
    always @(negedge m2) begin
        // Like the MMC1: of two writes in consecutive cycles only the first
        // counts.  Tetris resets its mapper with "inc $FFFF", which writes twice.
        if (rom_write & ~prev_write) begin
            if (cpu_d7)
                shift_x <= 5'b0;
            else if (shift[0]) begin
                shift_x <= 5'b0;
                case ({cpu_a14, cpu_a13})
                    2'b00: begin chr_4k <= value[4]; mirror <= value[1:0]; end
                    2'b01: chr0 <= value[2:0];
                    2'b10: chr1 <= value[2:0];
                    2'b11: if (~run) begin slot <= value[3:0]; we <= value[4]; end
                endcase
            end else
                shift_x <= value ^ 5'b10000;
        end
```

Walk through five writes sending a 5-bit value `b4 b3 b2 b1 b0` (starting from `shift = 10000`):
1. Write 1 (`cpu_d0 = b0`): `value = {b0, 1000}` = `b0 1 0 0 0`. `shift[0]` was `0`, so `shift` becomes `b0 1 0 0 0`.
2. Write 2 (`cpu_d0 = b1`): `shift` becomes `b1 b0 1 0 0`.
3. Write 3 (`cpu_d0 = b2`): `shift` becomes `b2 b1 b0 1 0`.
4. Write 4 (`cpu_d0 = b3`): `shift` becomes `b3 b2 b1 b0 1`. Now the sentinel `1` has reached `shift[0]`!
5. Write 5 (`cpu_d0 = b4`): `shift[0]` is `1`! `value` is `{b4, b3, b2, b1, b0}` — all five bits in order. The `case` latches `value` into the register picked by `{cpu_a14, cpu_a13}` and resets `shift_x <= 5'b0` (`shift = 10000`).

Look at two guards built right into those 14 lines:
- `~prev_write` (updated at the bottom of the block with `prev_write <= ~cpu_rw`) drops the second write of any back-to-back pair, making `inc $FFFF` safe.
- `2'b11: if (~run)` is the **slot and write-enable guard**: once `run` is `1` (a game is running), `$E000-$FFFF` writes are ignored completely.

Wait — there is a subtle bonus interaction here! When the loader programs PRG flash (`$8000-$FFFF`), `rom_write` is true on every flash write. Doesn't that feed garbage into the MMC1 shift register? Look at the flash unlock bytes in Section 2: `$AA` (`10101010`), `$A0` (`10100000`), and `$80` (`10000000`) **all have bit 7 (`cpu_d7`) set**. So every unlock/command write resets `shift_x` back to `0` long before 5 writes can ever accumulate! And whenever the loader deliberately writes a mapper register (`setreg` in `loader/loader.s`), it always sends `$80` to `$8000` first to start from a clean slate.

### 5.3 The link register and tri-state `cpu_d7`

Here is how the CPLD decodes `$6000-$7FFF` and implements the bit-banged SPI port (`hardware/cpld/mapper.v`, lines 78, 98–106, and 137–143):

```verilog
    // $6000-$7FFF: the link register, only in loader mode.
    wire link_addr  = romsel_n & cpu_a14 & cpu_a13 & ~run;
```

Why does `romsel_n & cpu_a14 & cpu_a13` mean `$6000-$7FFF`? Because `romsel_n` is high whenever `A15` is `0` (during `M2` high). So `A15 = 0`, `A14 = 1`, `A13 = 1` gives binary `011x xxxx xxxx xxxx` = `$6000-$7FFF`. And `& ~run` makes the entire register vanish as soon as a game starts.

**Writing to `$6000-$7FFF` (inside `always @(negedge m2)`):**
```verilog
        if (~cpu_rw & link_addr) begin
            mosi <= cpu_d0;
            sel  <= ~cpu_d1;
            sck  <= cpu_d7;
            if (cpu_d2) begin
                run <= 1'b1;
                we  <= 1'b0;
            end
        end
```
One byte written to `$6000` sets `MOSI` (bit 0), `/CS` (bit 1, stored inverted in `sel`), and `SCK` (bit 7). Setting bit 2 (`cpu_d2`, the `RUN` bit) transitions permanently into game mode (`run <= 1'b1`) and unconditionally forces flash write-enable off (`we <= 1'b0`) in the same clock edge.

**Reading from `$6000-$7FFF` (combinational):**
```verilog
    assign link_sck5  = sck;
    assign link_mosi5 = mosi;
    assign link_cs5   = ~sel;
    assign cpld_aux5  = run;

    // Reading the link register: READY between transactions, MISO in one.
    assign cpu_d7 = (m2 & cpu_rw & link_addr) ? (sel ? link_miso : link_ready) : 1'bz;
```

That last line introduces a vital hardware concept: **`1'bz` (high impedance / tri-state)**. `CPU_D7` is a shared party-line wire connected to the NES CPU, the NES's internal RAM, the PPU, the PRG flash, and the CPLD. At most **one** chip may drive a voltage onto that wire at any moment; everyone else must electronically disconnect their output driver (`1'bz`, "high-Z", like a switch opened to air).

So the CPLD only drives `cpu_d7` when **all** of these hold: `m2` is high (active phase of the bus cycle), `cpu_rw` is high (it is a read), and `link_addr` is true (`$6000-$7FFF` in loader mode). At every other moment, it outputs `1'bz` and stays out of the way.

And notice two clever economies in that single expression:
- **Multiplexing `READY` and `MISO` on one bit:** While `/CS` is high (`sel == 0`, between SPI transactions), reading `$6000` returns `link_ready`. Once the loader lowers `/CS` (`sel == 1`, inside a transaction), reading `$6000` returns `link_miso`.
- **Putting it on bit 7 (`cpu_d7`):** On the 6502 CPU, loading a byte sets the Negative (`N`) status flag directly from bit 7. So polling `READY` is just two instructions (`lda LINK; bpl @wait`), and shifting in `MISO` is `lda LINK; asl a` (pushing bit 7 straight into the Carry flag) — no bitmasks required, and no need to wire `cpu_d3`–`cpu_d6` to the CPLD.

### 5.4 Flash write-enable guard, CHR banking, and mirroring

Lines 119–135 of `hardware/cpld/mapper.v` are pure combinational logic (no clock):

```verilog
    assign {slot3, slot2, slot1, slot0} = slot;

    // The program flash is selected by /ROMSEL itself.  A write ends with M2
    // and not only with /ROMSEL, which comes later: the CPU holds its data
    // for just a few tens of ns.
    assign prg_oe_n = ~(~romsel_n & cpu_rw);
    assign prg_we_n = ~(we & m2 & ~romsel_n & ~cpu_rw);

    // The character flash is selected by PPU A13 and read by PPU /RD itself.
    assign chr_we_n = ~(we & ~ppu_wr_n);
    wire [2:0] bank = ppu_a12 ? chr1 : chr0;
    assign chr_a12 = chr_4k ? bank[0] : ppu_a12;
    assign chr_a13 = chr_4k ? bank[1] : chr0[1];
    assign chr_a14 = chr_4k ? bank[2] : chr0[2];

    // 0: one screen, lower.  1: one screen, upper.  2: vertical.  3: horizontal.
    assign ciram_a10 = mirror[1] ? (mirror[0] ? ppu_a11 : ppu_a10) : mirror[0];
```

- **`prg_oe_n` and `prg_we_n`**: Because `U3`'s `/CE` is wired to `/ROMSEL`, `prg_oe_n` goes low only on ROM reads (`~romsel_n & cpu_rw`), and `prg_we_n` goes low only on ROM writes while `we` is `1`. `/ROMSEL` is already gated by `M2` inside the console, but it arrives some 20 ns late. A flash chip takes the data at the moment `/WE` goes back to `1`, so `prg_we_n` looks at `M2` itself: the write ends while the CPU still holds the data on the bus.
- **`chr_we_n`**: `U4`'s `/CE` is `PPU_A13` (low for `$0000-$1FFF`) and `/OE` is `PPU_/RD`. The CPLD only needs to gate `PPU_/WR` with `we`. Whenever `we == 0`, `chr_we_n` is locked at `1` and the CHR flash cannot be written.
- **CHR banking**: Compare lines 129–132 with Python (`loader/sim/nes.py`, lines 81–85):
  ```python
  def chr_bank(self, ppu_addr):
      a12 = (ppu_addr >> 12) & 1
      if self.control & 0x10:
          return self.chr1 if a12 else self.chr0
      return (self.chr0 & 6) | a12
  ```
  In 4 KB mode (`chr_4k == 1`), `ppu_a12` picks between `chr0` (for `$0000-$0FFF`) and `chr1` (for `$1000-$1FFF`), driving all three upper address pins `chr_a14..12`. In 8 KB mode (`chr_4k == 0`), bit 0 of `chr0` is ignored and `ppu_a12` passes straight through to `chr_a12`, giving a contiguous 8 KB block.
- **Mirroring (`ciram_a10`)**: A 4-to-1 multiplexer choosing constant `0`, constant `1`, `ppu_a10` (vertical mirroring), or `ppu_a11` (horizontal mirroring) to control which half of the NES's 2 KB nametable RAM the PPU sees.

### 5.5 The take-over on the `ATTN` rising edge

Finally, lines 108–116 of `hardware/cpld/mapper.v` (and lines 70–76 of `loader/sim/nes.py`):

**Python (`loader/sim/nes.py`):**
```python
        if self.attn_s and not self.attn_d:      # ATTN rose: the take-over
            self.run = 0
            self.slot = 0
            self.we = 0
        self.attn_d = self.attn_s
        self.attn_s = attn
        self.prev_write = 0 if rw else 1
```

**Verilog (`hardware/cpld/mapper.v`):**
```verilog
        // The take-over: ATTN rose.
        if (attn_s & ~attn_d) begin
            run  <= 1'b0;
            slot <= 4'b0;
            we   <= 1'b0;
        end
        attn_d <= attn_s;
        attn_s <= link_attn;
        prev_write <= ~cpu_rw;
    end
```

Three subtle hardware design details sit in those eight lines:

1. **Clock-domain crossing (synchronizing `link_attn`)**: The ESP32 runs on its own clock, completely unrelated to the NES's `M2`. `link_attn` can change at *any* nanosecond, including right during an `M2` falling edge. Sampling it first into `attn_s` gives that flip-flop a full ~560 ns NES clock cycle to settle cleanly to a solid `0` or `1` before the next `M2` falling edge evaluates `attn_s & ~attn_d`.
2. **Rising-edge detection (`attn_s & ~attn_d`), not level detection**: Why detect only the *rising edge* of `ATTN`? Because the ESP32 holds `ATTN` high until the loader responds — and before the loader can respond, slot 0's 20-byte tail must switch the mapper to **slot 1**! If `ATTN = 1` forced `slot <= 0` on every cycle, the loader could never leave slot 0. With edge detection:
   - Cycle 1 after `ATTN` rises: `attn_s` becomes `1`, `attn_d` is still `0` (slot has not changed yet).
   - Cycle 2: `attn_s & ~attn_d` is true → `run <= 0`, `slot <= 0`, `we <= 0`, and `attn_d <= 1`.
   - Cycle 3 onward: both `attn_s` and `attn_d` are `1`, so `attn_s & ~attn_d` is false again, and slot 0 is free to switch to slot 1 even while `ATTN` stays high.
3. **Priority**: Because the `if (attn_s & ~attn_d)` block is placed *last* in `always @(negedge m2)`, Verilog's "last non-blocking assignment wins" rule guarantees that a take-over always wins even if the CPU happened to be writing `slot` or `run` on the exact same cycle.

---

## 6. Level shifting (5 V ↔ 3.3 V) and power filtering

The board straddles two voltage domains:
- **5 V domain:** NES card edge, PRG flash (`U3`), CHR flash (`U4`), CPLD (`U5`), lockout chip (`U6`), and bench shift registers (`U7`–`U10`).
- **3.3 V domain:** ESP32-WROOM-32E (`U1`) and future display header (`J4`).

Connecting a 5 V output directly to a 3.3 V ESP32 input risks damaging the ESP32. Connecting a 3.3 V output to a 5 V chip might not be recognized as a logic "1" unless the input thresholds allow it. This board handles both directions with plain resistors — no level-shifter ICs at all.

### 5 V → 3.3 V: resistor voltage dividers

For signals going from the 5 V CPLD to the 3.3 V ESP32 (`LINK_SCK5`, `LINK_MOSI5`, `LINK_CS5`, `JTAG_TDO5`, and `CPLD_AUX5`, which is high while a game runs), `hardware/gen/design.py` places a two-resistor voltage divider on each line:

```text
  CPLD output (5 V) ──[ 470 Ω ]──┬──► ESP32 input (~3.4 V)
                                 │
                              [ 1 kΩ ]
                                 │
                                GND
```

By Ohm's law, the voltage at the midpoint is:

```text
V_out = 5 V × 1000 / (470 + 1000) ≈ 3.40 V
```

That keeps the signal within the ESP32's input limits (at most 3.6 V; a console whose rail is at 5.25 V would give 3.57 V, and a CPLD output does not quite reach its supply anyway) while using low enough resistance (~1.47 kΩ total) that edges stay sharp for SPI speeds.

Two other 5 V → 3.3 V connections use different resistors for specific reasons (all from `hardware/gen/design.py` and `hardware/bom.csv`):
- **`M2` → `M2_SENSE` (`GPIO34`)**: Uses a much higher-impedance divider — `10 kΩ` in series and `22 kΩ` to ground (`≈ 3.44 V`) — because the NES CPU drives `M2` only weakly. As a bonus, when the cartridge is on the bench outside a console, those resistors pull `M2` quietly to ground so the CPLD keeps its power-on state.
- **`ESP_TCK`, `ESP_TMS`, `ESP_TDI` ↔ `JTAG_*`**: `1 kΩ` series resistors limit current into the ESP32 when an external 5 V JTAG programmer drives header `J3`.

### 3.3 V → 5 V: TTL input thresholds

Going the other way — `LINK_MISO`, `LINK_READY`, and `LINK_ATTN` from the 3.3 V ESP32 into the 5 V CPLD — uses **no resistors or level shifters at all**; the wires go straight into `U5`.

That works because of **TTL input thresholds**. Many 5 V CMOS chips require an input above roughly 70% of 5 V (~3.5 V) to guarantee a logic `1`, which a 3.3 V ESP32 cannot reliably reach. By contrast, a 5 V chip with **TTL-compatible inputs** treats anything below roughly 0.8 V as `0` and anything above roughly **2.0 V** as `1`. Both the `ATF1504AS` CPLD and the `74HCT595` bench shift registers have TTL-compatible inputs, so 3.3 V from the ESP32 is comfortably a solid logic `1`. (That is why `design.py` explicitly notes that `U7`–`U10` *must* be `74HCT595`, where the **T** stands for TTL thresholds — the plain `74HC595` would not reliably accept 3.3 V inputs on a 5 V supply.)

A few small pull-up and pull-down resistors keep floating inputs from causing trouble at boot or on the bench:
- `1 kΩ` pull-down on `LINK_ATTN` (`R4`): prevents a false take-over while the ESP32 is booting.
- `10 kΩ` pull-down on `JTAG_TCK` (`R3`): keeps the JTAG clock quiet when nothing drives it. It is ten times the `1 kΩ` series resistor from the ESP32 on purpose: the two form a divider, and with equal values the ESP32's 3.3 V would arrive as 1.65 V, which is not a `1` for anybody.
- `10 kΩ` pull-up on `ROMSEL_N` (`R2`): keeps the PRG flash deselected on the bench when no console drives the bus.
- `1 kΩ` pull-up + `10 µF` capacitor on ESP32 `EN`: creates roughly a 10 ms power-on reset delay.
- `1 kΩ` pull-down on `LINK_READY` (`R24`): no command is offered while the ESP32 starts or has no program. (The loader also copes with a floating line: a frame of noise fails its CRC and the selected game starts.)

### Power filtering

An NES provides 5 V on pin 36 of the card edge, and the ESP32 needs 3.3 V — but its radio draws sharp current bursts (up to roughly 350 mA for milliseconds, per `docs/design.md`). If those sudden steps hit the console's 5 V rail directly, they can sag the console's power or inject visible noise into its analog video circuit.

The board isolates the ESP32's supply with a simple RC filter and linear regulator (`U2`, `AP2115M-3.3`):

```text
  NES +5V ──┬──[ 1 Ω (R1) ]──┬──┬──► U2 (AP2115M-3.3 LDO) ──┬──┬──► +3.3V (ESP32)
            │                │  │                            │  │
         [10 µF]          [10 µF][100 µF]                 [10 µF][100 µF]
            │                │  │                            │  │
           GND              GND GND                         GND GND
```

During a millisecond radio burst, the `100 µF` capacitors (`C3` before the regulator, `C5` after it) act as local charge reservoirs, while the `1 Ω` resistor (`R1`) smooths the current drawn from the NES's 5 V rail. Every digital chip (`U1`, `U3`, `U4`, `U6`, `U7`–`U10`, and all four `VCC` pins of `U5`) also gets a local `100 nF` decoupling capacitor right next to its power pins to supply nanosecond switching currents.

For bench work outside a console, a Schottky diode (`D1`, `1N5819`) feeds 5 V from the serial header (`J2`, `PROG_5V`) onto `+5V` while blocking the console's 5 V from ever flowing backward into a connected USB-serial adapter.

---

## 7. The take-over trick and "the console programs its own cartridge"

Now put every piece together and trace a full game upload from Bluetooth to the game's title screen, down at the level of bus signals.

```mermaid
sequenceDiagram
    participant ESP as ESP32 (U1)
    participant CPLD as CPLD (U5)
    participant CPU as NES 6502 CPU
    participant Flash as PRG/CHR Flash (U3, U4)

    Note over ESP: Receives .nes over BLE,<br/>checks SHA-256 in own flash
    ESP->>CPLD: Arms SPI target, raises READY, raises ATTN
    CPLD->>Flash: After 2 M2 edges: run=0, slot=0, we=0
    CPU->>Flash: Fetches NOP ($EA) sled in slot 0 -> reaches $FFE6
    CPU->>CPLD: 20-byte TAIL writes slot=1 to $E000, jumps to reset
    CPU->>CPU: Turns off NMI/video/audio, copies ~1.3 KB loader to RAM
    loop 56-byte chunks over SPI (~6 KB/s)
        CPU->>CPLD: Polls $6000 bit 7 (READY), lowers /CS, clocks SCK/MOSI/MISO
        CPLD->>ESP: Forwards SPI bits
        CPU->>CPLD: Sets slot + we=1 via $E000
        CPU->>Flash: Writes PRG directly, CHR via PPU $2006/$2007
        CPU->>CPLD: Closes we=0 (slot 0)
    end
    CPU->>Flash: Computes CRC-16 over 32 KB PRG & CHR, logs selected slot
    CPU->>CPU: 57-byte RAM stub clears RAM
    CPU->>CPLD: Writes game slot (we=0) to $E000, writes RUN to $6000
    CPU->>Flash: jmp ($FFFC) -> game starts!
```

### Step 1: Take-over without a reset pin

The cartridge cannot pull a CPU reset pin because the card edge does not have one. Instead, the cartridge controls **every instruction byte the CPU fetches**.

1. After receiving and SHA-256-verifying a `.nes` file in its own flash, the ESP32 arms its SPI target with the first command, raises `LINK_READY`, and then raises `LINK_ATTN`.
2. Two falling edges of `M2` later (~1.1 µs), the CPLD sets `run = 0`, `slot = 0`, `we = 0`. Between two CPU cycles, `SLOT3..0` change to `0000`, swapping `U3` to **slot 0**.
3. Slot 0 is filled with `NOP` instructions (`$EA`, 2 CPU cycles each) from `$8000` all the way to `$FFE5`. Even if the CPU was in the middle of a multi-byte instruction, the operand bytes it reads are `$EA`, after which it simply slides forward through `NOP`s until it hits `$FFE6` (at most 32,742 `NOP`s ≈ 65,484 cycles, roughly 36–37 ms on NTSC) — or even sooner if an NMI or IRQ fires, because all three 6502 interrupt vectors (`$FFFA`, `$FFFC`, `$FFFE`) also point to `$FFE6`.
4. At `$FFE6-$FFF9` sit the 20 bytes of `TAIL` (`loader/loader.s`, lines 154–168):
   ```asm
   .macro TAIL
       sei
       lda #$80
       sta $8000           ; clears the mapper's shift register
       lda #1              ; slot 1, no flash writes
       ldx #5
   :   sta $E000           ; the fifth write switches the slot
       lsr a
       dex
       bne :-
       jmp reset
       .word $FFE6         ; NMI
       .word $FFE6         ; reset
       .word $FFE6         ; IRQ
   .endmacro
   ```
   The 5th write to `$E000` switches `SLOT3..0` from `0000` to `0001`. Because **slot 1 has the exact same 20 bytes at `$FFE6-$FFF9`**, the CPU finishes the loop and executes `jmp reset` into slot 1 without noticing the ROM swapped under its feet.

Why split the loader across *two* slots instead of putting the loader in slot 0? Because any code sitting in slot 0 could be entered in the middle at the random moment of a take-over. Putting only `NOP`s and the 20-byte `TAIL` in slot 0 shrinks that vulnerable window to just 20 bytes (`$FFE6-$FFF9`). If a game happens to be executing its own code inside those exact 20 addresses when `ATTN` rises, it might jump into the middle of `TAIL` and miss slot 1. The ESP32 handles that by timing out after 1 second if no loader answers and pulsing `ATTN` again (up to three tries total), catching the CPU somewhere else.

### Step 2: Moving to RAM and bit-banging SPI

`reset` disables NMI, video output, and audio, clears the console's 2 KB of internal RAM, and copies the loader (`RAMCODE` plus a 57-byte `STUB`) into RAM. Running from RAM is mandatory: the moment the loader switches `SLOT0`–`SLOT3` to a game slot or starts erasing/writing `U3`, slot 1 disappears from `$8000-$FFFF` and `U3` returns busy status bits instead of code.

*(At power-on, the loader also runs automatically because the CPLD powers up in slot 0. It scans the slot log in CHR flash, checks `LINK_READY` once — and if no ESP32 command is waiting, or even if the ESP32 is missing or unprogrammed, it boots the last selected game by itself.)*

When a command is waiting (`LINK_READY` high, seen on `$6000` bit 7), the loader turns the screen solid blue and exchanges a 64-byte SPI frame (up to 56 payload bytes plus a 6-byte header and CRC-8; 64 bytes is the ESP32 SPI target's non-DMA buffer limit, see `docs/link-protocol.md`). Here is the entire bit-banged SPI byte loop (`loader/loader.s`, lines 518–538):

```asm
; Sends A, returns the byte that came meanwhile.  Keeps Y.
exchange:
    sta shift
    ldx #8
@bit:
    lda #0
    asl shift
    rol a               ; the bit to send, clock low
    sta LINK
    ora #SCK
    sta LINK            ; clock high: the ESP32 reads the bit
    lda LINK            ; and its bit is on the line
    asl a
    bcc @next
    inc shift
@next:
    dex
    bne @bit
    lda #0
    sta LINK            ; clock low
    lda shift
    rts
```

Because the NES CPU generates `SCK` itself (SPI mode 0, MSB first, roughly 35 CPU cycles per bit ≈ 6 KB/s), the ESP32 is the **SPI target** and never has to race the NES bus. Between transactions, the loader raises `/CS` and simply waits for the ESP32 to drop `READY` and raise it again when the next command is armed.

### Step 3: Writing PRG flash directly, and CHR flash through the PPU

- **PRG flash (`U3`):** The loader writes `slot | $10` (`we = 1`) to `$E000`. Now any CPU write to `$8000-$FFFF` drives `PRG_/WE` low (`~romsel_n & ~cpu_rw & we`). Because `A0`–`A14` come straight from the CPU, CPU addresses `$D555` and `$AAAA` place `$5555` and `$2AAA` directly on `U3`'s low 15 address pins:
  ```asm
  prg_unlock:
      lda #$AA
      sta $D555
      lda #$55
      sta $AAAA
      rts
  ```
  After sending the unlock + `$A0` + target byte (or `$80` + unlock + `$30` for erase) and polling until the flash finishes, the loader calls `close` (`slot = 0`, `we = 0`).

- **CHR flash (`U4`):** The CPU has **no wires** to `U4` — only the PPU does! So with video rendering turned off, the loader writes to `U4` indirectly through the PPU's address and data registers (`$2006` `PPUADDR`, `$2007` `PPUDATA`). Whenever the CPU writes `$2007`, the PPU drives its current VRAM address onto `PPU_A0`–`PPU_A13`, puts the byte on `PPU_D0`–`PPU_D7`, and pulses `PPU_/WR` low — which the CPLD gates with `we` to drive `CHR_/WE`.

  There is a neat puzzle here: `U4`'s `/CE` is `PPU_A13`, so `U4` is only selected for PPU addresses `$0000-$1FFF` (13 bits). How can the PPU ever address `$5555` and `$2AAA` (15 bits) to unlock `U4`? **By using the mapper's own 4 KB CHR bank registers!** In 4 KB mode:
  - Setting `CHR1 = 5` (`101` binary) makes PPU `$1555` (`PPU_A12 = 1`, low 12 bits `$555`) appear on `U4`'s pins `A14..A0` as `101_0101_0101_0101` = **`$5555`**.
  - Setting `CHR0 = 2` (`010` binary) makes PPU `$0AAA` (`PPU_A12 = 0`, low 12 bits `$AAA`) appear on `U4`'s pins `A14..A0` as `010_1010_1010_1010` = **`$2AAA`**.
  - Then `CHR0` switches to the target byte's 4 KB bank (`addr[14:12]`) so writing PPU `$0000 + (addr & $0FFF)` hits the exact destination byte.

Writing a full 64 KB image (erasing sectors at 25 ms each, transferring and programming bytes at ~6 KB/s, and verifying both 32 KB halves with CRC-16 at ~1.5 s per chip) takes roughly **half a minute**.

### Step 4: Clean hand-off to the game

When the ESP32 sends `START`, the loader sets the game's initial MMC1 control and CHR registers, and jumps to the tiny 57-byte `launch` stub sitting at the bottom of the stack page (`$0100`). That stub clears the rest of the NES's 2 KB RAM (essential because Tetris and TetrisGYM both store warm-boot markers in RAM and would misread each other's high-score data), shifts the game's slot into `$E000` with `we = 0`, writes `CS_HIGH | RUN` (`$06`) to `$6000` to exit loader mode permanently, and executes `jmp ($FFFC)` — jumping through the game's own reset vector.

### The bootstrap problem: "the first loader"

There is one obvious chicken-and-egg catch: a brand-new flash chip is blank (`$FF`), and without a loader already in slots 0 and 1, the NES cannot program itself (and the loader also refuses to erase or overwrite slots 0 and 1 to protect itself).

The board supports two ways to write the first loader (`docs/design.md`):
1. **External chip programmer:** Program `U3` with `loader/build/loader.bin` in a PLCC-32 adapter before soldering it to the board.
2. **On-board bench writer (out of the console):** Four `74HCT595` serial-in, parallel-out shift registers (`U7`–`U10`) are daisy-chained from three ESP32 GPIOs (`SR_DATA`, `SR_CLK`, `SR_LATCH`) to drive all 26 CPU signals needed to imitate write cycles (`CPU_A0`–`A14`, `CPU_RW`, `CPU_D0`–`D7`, `M2`, `ROMSEL_N`). Their outputs are held high-impedance (`/OE` pulled to `+5V` by `R21`) unless **both** solder jumper `JP1` is bridged with solder **and** the ESP32 drives `PROG_EN` high (turning on MOSFET `Q1`, `2N7002`). On cartridges handed out for console use, `JP1` stays open so `U7`–`U10` can never contend with the NES bus. The bench writer cannot read the flash back, but it notices an open `JP1` (`M2` does not move) and a mapper that does not react (its "a game runs" line stays low).

---

## 8. How it is tested without hardware — and what that does *not* prove

Because nothing has been built yet, confidence in the design currently rests on four layers of simulation and cross-checking:

1. **Directed Verilog test bench (`hardware/cpld/mapper_tb.v`, run with `iverilog`):**
   Drives `mapper.v` with plausible nanosecond timing (560 ns cycles, 20 ns `/ROMSEL` delay after `M2`) and checks power-on defaults, PRG/CHR `/OE` and `/WE` gating, 4 KB and 8 KB CHR banking, all four mirroring modes, back-to-back writes (`inc $FFFF`), link reads/writes and `1'bz` bus release, game-mode lockouts, `ATTN` take-over latency, and the slow cycles produced by the `74HCT595` bench writer.
2. **Full-system Python simulator (`loader/sim/nes.py`):**
   Combines a 6502 CPU emulator (`py65`) with Python models of `Mapper`, `Flash` (command state machine, busy timings, bit-clearing writes), `Ppu`, and `Esp` to execute the *actual assembled 6502 loader binary*. The test suite exercises full PRG + CHR uploads, error/refusal handling, booting without an ESP32, a floating `READY` line, slot persistence across power cycles, 4 KB log-sector rollover, flash write failures, 80 power cuts and Resets in the middle of a write, and 300 random-moment take-overs:

   | Stand-in game (150 random take-overs each) | First try | After retry | Failed |
   |---|---|---|---|
   | Never executes at `$FFD0-$FFF9` | 150 | 0 | 0 |
   | Spends four-fifths of its time at `$FFD0-$FFF9` | 137 | 13 | 0 |

3. **Trace replay between Python and Verilog (`hardware/cpld/test.sh ../../loader/build/mapper.trace`):**
   When the loader test suite runs with `--trace`, `nes.py` records about **850,000 CPU cycles** of bus inputs alongside every register value of Python's `Mapper`. `mapper_tb.v` then replays that entire trace into the real Verilog `mapper.v` and asserts that every observable pin (`slot`, `run`, `sck`, `mosi`, `/CS`, `cpu_d7` link reads, CHR bank outputs, `ciram_a10` mirroring, and `chr_we_n`) matches after every single cycle. Current result: **0 differences**. (Separately, `check_pins.py` verifies that all 31 ports and pin numbers in `mapper.v` match `CPLD_PINS` in `hardware/gen/design.py`.)

4. **The same tests against the fuse map (`hardware/cpld/test.sh --gate mapper.jed`):**
   `jed2v.py` turns the fuses back into a Verilog model: the actual macrocells, with rough delays. The directed tests and the trace replay run against it unchanged, also with 0 differences. This catches what layers 1 to 3 cannot: a synthesis tool or fitter that understood `mapper.v` differently from the simulator. It has caught one: in the ATF1504AS the fuse that inverts a flip-flop's input also sets the flip-flop's value at power-on. An earlier fuse map, made with Atmel's own fitter, would have woken up in game mode on slot 15 instead of in the loader. The Verilog model that fitter writes does not say how flip-flops start, and the test had simply assumed 0. It is still not a timing analysis: the bench uses one typical console timing, not the worst cases.

### What simulation does *not* prove

A passing simulation only proves that the design is consistent with **its own model** of the hardware. Several real-world unknowns remain open (`docs/design.md`, `README.md`):

- **The last step to the chip:** the JTAG file `mapper.svf` exists, but it has never been played into a chip.
- **Cycle-accurate NES CPU and PPU behaviour:** `py65` steps whole instructions without 6502 dummy bus cycles, `Ppu` is a minimal model, and the take-over tests used stand-in games rather than real Tetris/TetrisGYM ROMs. Running the loader in a real NES emulator (with this mapper added) is still needed.
- **Writing CHR flash through PPU `$2007` on real silicon:** CHR RAM cartridges prove that the PPU generates a `PPU_/WR` write pulse on `$2007` writes, but programming an `SST39SF040` flash chip through `$2007` has not been proven on a real NES. If real PPU timing fails to satisfy the flash's write-pulse rules, the board would need another path to program `U4`.
- **Analog and real-world timing:** Whether `/ROMSEL` still reflects the cycle's address at `negedge m2` across real console revisions, whether the 1 Ω / 100 µF filter prevents 5 V dips and video interference during ESP32 radio bursts.
- **Physical fit:** Whether the ESP32 module and PLCC-32 flash packages clear the inside of a standard NES cartridge shell, and confirming which face of the PCB points toward the cartridge label.

---

## 9. Glossary

- **Active-low (`/` or `_n`):** A signal whose "on" or "asserted" state is logic `0` (0 V) rather than `1` (5 V). Examples: `/ROMSEL`, `/WE`, `prg_oe_n`.
- **Address bus / Data bus:** Parallel groups of wires carrying a memory location (address) and the byte being read or written (data).
- **Bank switching:** Replacing upper address pins of a large memory chip with values from a mapper register so a CPU or PPU with a small address space can access more memory in chunks ("banks").
- **Bit-banging:** Implementing a serial protocol like SPI in software by toggling individual output bits and sampling input bits one by one, instead of using dedicated peripheral hardware.
- **Bus contention:** Two chips driving different voltages onto the same wire at the same time, causing corrupt data and excessive current.
- **Chip Enable (`/CE`), Output Enable (`/OE`), Write Enable (`/WE`):** Standard control pins on parallel memory chips: `/CE` selects the chip, `/OE` lets it drive data onto the bus during a read, and `/WE` strobes a write.
- **CHR / PRG:** NES terms for **CH**a**R**acter memory (tile graphics on the PPU bus) and **PR**o**G**ram memory (6502 code and data on the CPU bus).
- **CIC:** Checking Integrated Circuit — Nintendo's lockout chip used in front-loading NES consoles (replaced here by an optional ATtiny13A running `avrciczz`).
- **Combinational logic:** Stateless digital gates (`assign` in Verilog) whose outputs depend only on their current inputs, updating after a few nanoseconds with no clock.
- **CPLD (Complex Programmable Logic Device):** A non-volatile programmable logic chip built from macrocells; instant-on, deterministic nanosecond timing, and available in native 5 V parts.
- **Decoupling capacitor:** A small capacitor (typically `100 nF`) placed right beside a chip's power pins to supply brief high-frequency current spikes locally.
- **Fitting:** Mapping synthesized logic equations and flip-flops onto the specific macrocells, routing channels, and physical pins of a CPLD.
- **Flip-flop (register):** A 1-bit clocked storage element (`reg` in Verilog) that captures its input on a clock edge and holds that value until the next edge.
- **HDL (Hardware Description Language):** A language such as Verilog or VHDL used to describe digital circuits rather than sequential CPU instructions.
- **High-impedance (`1'bz` / tri-state):** A third output state besides `0` and `1` in which a pin disconnects itself electrically from a shared wire so another chip can drive it.
- **JTAG:** A standard 4-wire serial interface (`TCK`, `TMS`, `TDI`, `TDO`) used here on header `J3` to program the CPLD's internal non-volatile configuration.
- **LDO (Low-Dropout) regulator:** A linear voltage regulator (here `AP2115M-3.3`) that steps 5 V down to a steady 3.3 V by shedding the excess voltage as heat.
- **Macrocell:** The basic building block of a CPLD, pairing programmable AND/OR logic with one flip-flop (the `ATF1504AS` has 64).
- **Mapper / MMC1:** Cartridge hardware that extends the NES's fixed address space via bank switching and nametable mirroring control. MMC1 is Nintendo's serial-configured mapper used by Tetris.
- **Mirroring (`CIRAM_A10`):** How the NES maps its 2 KB internal screen RAM onto a 4-screen virtual grid (vertical, horizontal, or single-screen).
- **NMI (Non-Maskable Interrupt):** A hardware interrupt fired by the PPU at the start of vertical blank (once per video frame, if enabled), jumping through vector `$FFFA`.
- **PPU (Picture Processing Unit):** The NES's video chip, connected to the cartridge over its own parallel address and data bus.
- **Pull-up / Pull-down resistor:** A resistor tying a signal line gently to `VCC` (pull-up) or `GND` (pull-down) so it holds a known logic level when nothing is actively driving it.
- **Shift register:** A chain of flip-flops that shifts bits in one at a time. Used both inside the mapper (to receive 5-bit MMC1 writes) and as external chips (`74HCT595`) for the bench writer.
- **SPI (Serial Peripheral Interface):** A 4-wire synchronous serial bus (`SCK` clock, `MOSI` controller-to-target data, `MISO` target-to-controller data, `/CS` active-low chip select).
- **TTL vs. CMOS input thresholds:** Logic-level voltage cutoffs. 5 V TTL-compatible inputs read anything above roughly 2.0 V as `1` (accepting 3.3 V signals directly), whereas 5 V CMOS inputs typically need ~3.5 V.
- **Voltage divider:** Two resistors in series from a signal to ground whose midpoint outputs a fixed fraction of the input voltage (here 470 Ω and 1 kΩ step 5 V down to ~3.4 V).
