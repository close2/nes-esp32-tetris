// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
Writes the loader to an empty cartridge on the bench.

In a console, the loader in slot 0 writes the flash. A new cartridge has no
  loader, so for this one time four shift registers stand in for the console:
  they drive the address lines, the data lines, R/W, M2 and /ROMSEL of the
  card edge. Their outputs are only on while jumper JP1 is closed and the
  ESP32 asks for it.

The cartridge must not be in a console for this: two drivers would fight
  over the same lines. $BenchBus.console-runs is a last check, not a
  protection; the protection is the open jumper.

The shift registers can only write. Whether the loader arrived is seen when
  the cartridge goes into a console and the loader answers. What can be seen
  here is that the lines reach the cartridge ($CpuBus.reaches-cartridge) and
  that the mapper follows them ($CpuBus.in-game-mode).
*/

import gpio
import spi

import .ines
import .manager

/** The lines of the card edge that a console's CPU drives. */
interface CpuBus:
  /** Whether a console drives the lines already. */
  console-runs -> bool
  /** Whether what this bus drives arrives at the card edge. Only while it is on. */
  reaches-cartridge -> bool
  /** Whether the mapper says that it is in game mode. */
  in-game-mode -> bool
  on -> none
  off -> none
  /** One write cycle: $value to $address. */
  write address/int value/int -> none

/**
The card edge as the shift registers drive it.

The chain is U7 (A0 to A7), U8 (A8 to A14, R/W), U9 (D0 to D7), U10 (M2,
  /ROMSEL). The byte for U10 is shifted first.
*/
class BenchBus implements CpuBus:
  static M2_ ::= 0x01
  static ROMSEL-N_ ::= 0x02
  static READ_ ::= 0x80

  bus_/spi.Bus
  device_/spi.Device
  enable_/gpio.Pin
  sense_/gpio.Pin
  game_/gpio.Pin
  frame_/ByteArray ::= ByteArray 4

  /** $game is the input that is high while the mapper is in game mode. */
  constructor --data/int --clock/int --latch/int --enable/int --m2-sense/int --game/gpio.Pin:
    game_ = game
    enable_ = gpio.Pin enable --output --value=0
    sense_ = gpio.Pin m2-sense --input
    bus_ = spi.Bus --mosi=data --clock=clock
    // The registers take the shifted bits to their outputs when the latch
    // line rises, which is what a chip-select line does after a transfer.
    device_ = bus_.device --cs=latch --frequency=2_000_000

  /** Whether M2 toggles, which means that the cartridge is in a running console. */
  console-runs -> bool:
    first := sense_.get
    2000.repeat: if sense_.get != first: return true
    return false

  /** Moves M2 and looks whether it moves. It stays still if jumper JP1 is open. */
  reaches-cartridge -> bool:
    4.repeat:
      put_ M2_ | ROMSEL-N_ 0 READ_ 0
      high := sense_.get
      rest_ 0
      if high != 1 or sense_.get != 0: return false
    return true

  in-game-mode -> bool: return game_.get == 1

  /** Switches the outputs on, with the bus at rest. */
  on -> none:
    rest_ 0
    enable_.set 1

  off -> none:
    enable_.set 0

  /** One write cycle of the CPU: $value to $address. */
  write address/int value/int -> none:
    low := address & 0xff
    high := (address >> 8) & 0x7f
    // /ROMSEL is low while M2 is high and the address is $8000 or above.
    selected := address & 0x8000 != 0 ? 0 : ROMSEL-N_
    put_ ROMSEL-N_ value high low
    put_ M2_ | selected value high low
    // The mapper looks at /ROMSEL when M2 falls, so /ROMSEL follows later, as
    // it does in a console.
    put_ selected value high low
    put_ ROMSEL-N_ value high low
    rest_ value
    // A cycle that writes nothing. Like the MMC1, the mapper ignores a write
    // that directly follows another one.
    put_ M2_ | ROMSEL-N_ value READ_ 0
    rest_ value

  rest_ value/int -> none:
    put_ ROMSEL-N_ value READ_ 0

  put_ control/int data/int high/int low/int -> none:
    frame_[0] = control
    frame_[1] = data
    frame_[2] = high
    frame_[3] = low
    device_.write frame_

  close -> none:
    off
    device_.close
    bus_.close
    enable_.close
    sense_.close

/**
Programs slots 0 and 1 of the program flash through a $CpuBus.

The steps are those of the SST39SF040 data sheet. The mapper must be in
  loader mode, which it is after power-on.
*/
class BenchWriter implements LoaderWriter:
  static SECTOR_ ::= 4096
  static SLOT_ ::= 32768
  bus_/CpuBus

  constructor .bus_:

  write-loader source/Source [progress] -> none:
    if source.size != LOADER-SIZE: throw "a loader has $LOADER-SIZE bytes"
    if bus_.console-runs: throw "the cartridge is in a console: take it out first"
    // In game mode the mapper does not let anybody write the flash.
    if bus_.in-game-mode: throw "the mapper is in game mode: switch the supply off and on, then try again"
    bus_.on
    try:
      if not bus_.reaches-cartridge: throw "the shift registers do not reach the cartridge: close jumper JP1"
      slots := LOADER-SIZE / SLOT_
      slots.repeat: | slot |
        // The slot, with flash writes allowed.
        register_ 0x10 | slot
        (SLOT_ / SECTOR_).repeat: | sector |
          unlock_
          flash_ 0x5555 0x80
          unlock_
          flash_ sector * SECTOR_ 0x30
          sleep --ms=30  // A sector takes at most 25 ms.
        progress.call (slot * 100 + 8) / slots
        for from := 0; from < SLOT_; from += 256:
          chunk := source.read --from=slot * SLOT_ + from --to=slot * SLOT_ + from + 256
          chunk.size.repeat:
            value := chunk[it]
            if value != 0xff:
              unlock_
              flash_ 0x5555 0xa0
              // A byte takes at most 20 microseconds, less than the next cycle.
              flash_ from + it value
          progress.call (slot * 100 + 8 + (from + 256) * 92 / SLOT_) / slots
      register_ 0x00
      // The last write of the loader before a game: the mapper goes to game mode.
      // If it does not, it did not follow the writes before either.
      bus_.write 0x6000 0x06
      if not bus_.in-game-mode: throw "the mapper does not react: program the mapper chip first"
    finally:
      bus_.off

  unlock_ -> none:
    flash_ 0x5555 0xaa
    flash_ 0x2aaa 0x55

  // The flash sees the low 15 address bits; the CPU reaches it from $8000.
  flash_ address/int value/int -> none:
    bus_.write 0x8000 | address value

  /**
  Sets the slot register of the mapper, which in loader mode sits where the
    MMC1 has its program bank register: a write with bit 7 set clears the
    shift register, then five writes carry one bit each, lowest first.
  */
  register_ value/int -> none:
    bus_.write 0x8000 0x80
    5.repeat: bus_.write 0xe000 (value >> it) & 1
