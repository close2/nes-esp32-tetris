// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
A stand-in for the console, the loader and the two flash chips, for tests on
  a computer.

It follows docs/link-protocol.md, and its flash behaves like NOR flash:
  writing can only clear bits, erasing sets a whole 4 KB sector to ones.
*/

import ..src.ines
import ..src.link
import ..src.protocol

class FakeLoader implements Link:
  static VERSION ::= 1
  static SLOT-SIZE ::= 32 * 1024

  /** The program flash and the character flash, 512 KB each. */
  flash/List ::= [ByteArray 16 * SLOT-SIZE --initial=0xff, ByteArray 16 * SLOT-SIZE --initial=0xff]
  /** Whether the console is switched on. */
  powered/bool := true
  /** The image slot the console runs, or null while the loader has the console. */
  running/int? := null
  /** The control value of the last start. */
  control/int? := null
  /** The selected image slot, 0 for none. */
  selected/int := 0
  selected-raw_/int := 0
  selected-control/int := 0
  attention_/bool := false
  /** The number of take-overs that go wrong. */
  deaf/int := 0
  /** Makes the next write to flash fail, like a worn-out chip. */
  fail-next-write/bool := false
  /** The number of START commands that arrive damaged. */
  damaged-starts/int := 0
  /** Counts how often the selected slot was written. */
  selections/int := 0
  /** Counts the transactions. */
  transactions/int := 0

  last-sequence_/int := 0xff
  last-status_/int := STATUS-OK
  last-data_/ByteArray := #[]

  attention value/bool -> none:
    attention_ = value
    if value and powered:
      if deaf > 0: deaf--
      else: running = null

  exchange command/ByteArray --timeout/Duration -> ByteArray:
    if not powered or running != null: throw DEADLINE-EXCEEDED-ERROR
    transactions++
    report := encode-report --sequence=last-sequence_ --status=last-status_ last-data_
    execute_ command
    return report

  game-runs -> bool: return powered and running != null

  close -> none:

  // Flash slots 0 and 1 are the loader's; image slot 1 is flash slot 2.
  user_ flash-slot/int -> int: return flash-slot < 2 ? 0 : flash-slot - 1

  execute_ bytes/ByteArray -> none:
    last-data_ = #[]
    last-sequence_ = bytes[1]
    size := COMMAND-HEADER-SIZE + bytes[5]
    is-damaged := (crc8 bytes --to=size) != bytes[size]
    if bytes[0] == COMMAND-START and damaged-starts > 0:
      damaged-starts--
      is-damaged = true
    if is-damaged:
      last-status_ = STATUS-BAD-CRC
      return
    last-status_ = STATUS-OK
    command := bytes[0]
    target := bytes[2] >> 7
    slot := bytes[2] & 0x0f
    payload := bytes[COMMAND-HEADER-SIZE..size]
    if command == COMMAND-NOP:
      return
    if command == COMMAND-HELLO:
      last-data_ = #[VERSION, selected-raw_]
    else if command == COMMAND-ERASE:
      if slot < 2:
        last-status_ = STATUS-REFUSED
        return
      from := slot * SLOT-SIZE + bytes[3] * SECTOR-SIZE
      flash[target].fill --from=from --to=from + SECTOR-SIZE 0xff
    else if command == COMMAND-WRITE:
      if slot < 2:
        last-status_ = STATUS-REFUSED
        return
      at := slot * SLOT-SIZE + ((bytes[3] << 8) | bytes[4])
      payload.size.repeat: flash[target][at + it] &= payload[it]
      if fail-next-write:
        fail-next-write = false
        flash[target][at] ^= 0x01
        last-status_ = STATUS-FLASH
    else if command == COMMAND-READ:
      at := slot * SLOT-SIZE + ((bytes[3] << 8) | bytes[4])
      last-data_ = flash[target][at..at + payload[0]].copy
    else if command == COMMAND-SUM:
      crc := crc16 flash[target] --from=slot * SLOT-SIZE --to=(slot + 1) * SLOT-SIZE
      last-data_ = #[crc >> 8, crc & 0xff]
    else if command == COMMAND-SELECT:
      select-raw bytes[2] --control=bytes[3]
    else if command == COMMAND-START:
      running = user_ bytes[2]
      control = bytes[3]
    else:
      last-status_ = STATUS-UNKNOWN

  /** Writes the loader's record of the selected flash slot. */
  select-raw flash-slot/int --control/int -> none:
    selections++
    selected-raw_ = flash-slot
    selected = user_ flash-slot
    selected-control = control

  /** What the console would read from image slot $user-slot: 32 KB of program, 32 KB of characters. */
  slot-content user-slot/int -> ByteArray:
    slot := user-slot + 1
    return flash[0][slot * SLOT-SIZE..(slot + 1) * SLOT-SIZE] + flash[1][slot * SLOT-SIZE..(slot + 1) * SLOT-SIZE]

/** Builds an iNES file with recognisable content. */
make-rom --prg-units/int=2 --chr-units/int=2 --mapper/int=1 --flags6/int=0 --seed/int=1 -> ByteArray:
  rom := ByteArray HEADER-SIZE + prg-units * 16384 + chr-units * 8192
  rom.replace 0 #['N', 'E', 'S', 0x1a, prg-units, chr-units, ((mapper & 0x0f) << 4) | flags6, mapper & 0xf0]
  value := seed
  for i := HEADER-SIZE; i < rom.size; i++:
    value = (value * 1103515245 + 12345) & 0x7fffffff
    rom[i] = value >> 16
  // A stretch of erased-looking bytes, which the programmer skips.
  rom.fill --from=HEADER-SIZE + 1000 --to=HEADER-SIZE + 1300 0xff
  return rom
