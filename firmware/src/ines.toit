// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
Game images in the iNES file format (`.nes`).

The cartridge gives every image a slot of 32 KB of program memory and 32 KB
  of character memory, and its mapper implements the part of Nintendo's MMC1
  that needs no program banking. That fits Tetris, TetrisGYM and Dr. Mario,
  and every game without a mapper (NROM).
*/

SLOT-PRG-SIZE ::= 32 * 1024
SLOT-CHR-SIZE ::= 32 * 1024
HEADER-SIZE ::= 16
/** The largest file a slot can hold. */
MAX-FILE-SIZE ::= HEADER-SIZE + SLOT-PRG-SIZE + SLOT-CHR-SIZE

MAPPER-NROM ::= 0
MAPPER-MMC1 ::= 1

/** Something that holds the bytes of a file, such as the staging area. */
interface Source:
  size -> int
  read --from/int --to/int -> ByteArray

/** A $Source in memory. */
class BytesSource implements Source:
  bytes/ByteArray
  constructor .bytes:
  size -> int: return bytes.size
  read --from/int --to/int -> ByteArray: return bytes[from..to]

/**
A game image that fits a slot.

The image is not copied: the program and character data stay in the $Source
  and are read in pieces.
*/
class Image:
  source/Source
  header/ByteArray
  prg-size/int
  chr-size/int
  mapper/int

  /**
  Reads the header of the file in $source and checks that the cartridge can
    run it.

  Throws a string that says what is wrong otherwise.
  */
  constructor .source:
    if source.size < HEADER-SIZE: throw "not an iNES file: too short"
    header = source.read --from=0 --to=HEADER-SIZE
    if header[0] != 'N' or header[1] != 'E' or header[2] != 'S' or header[3] != 0x1a:
      throw "not an iNES file: wrong signature"
    prg-size = header[4] * 16 * 1024
    chr-size = header[5] * 8 * 1024
    mapper = (header[6] >> 4) | (header[7] & 0xf0)
    if header[6] & 0x04 != 0: throw "files with a trainer are not supported"
    if mapper != MAPPER-NROM and mapper != MAPPER-MMC1:
      throw "mapper $mapper is not supported (only 0 and 1)"
    if prg-size != 16 * 1024 and prg-size != 32 * 1024:
      throw "program size $(prg-size / 1024) KB is not supported (16 or 32 KB)"
    if chr-size == 0: throw "games with character RAM are not supported"
    if chr-size > SLOT-CHR-SIZE:
      throw "character size $(chr-size / 1024) KB is not supported (at most 32 KB)"
    if source.size < HEADER-SIZE + prg-size + chr-size: throw "file is shorter than its header says"

  /** The size of the file without anything after the character data. */
  file-size -> int:
    return HEADER-SIZE + prg-size + chr-size

  /** Whether the game has battery-backed memory, which the cartridge lacks. */
  wants-battery -> bool:
    return header[6] & 0x02 != 0

  /**
  The value the loader writes to the control register of the mapper before
    it starts the game.

  A game with a mapper sets the register itself. A game without one relies
    on the wiring of its board, which the header describes.
  */
  control -> int:
    // Bit 4: 4 KB character banks. Bits 0 and 1: 2 = vertical mirroring,
    // 3 = horizontal mirroring.
    if mapper == MAPPER-MMC1: return 0x10
    return header[6] & 0x01 != 0 ? 0x02 : 0x03

  /**
  Reads the program bytes the console sees at $from to $to (0 to 32 KB).

  A 16 KB program appears twice.
  */
  prg --from/int --to/int -> ByteArray:
    if not 0 <= from <= to <= SLOT-PRG-SIZE: throw "OUT_OF_RANGE"
    if prg-size == SLOT-PRG-SIZE or to <= prg-size:
      return source.read --from=HEADER-SIZE + from --to=HEADER-SIZE + to
    result := ByteArray to - from
    (to - from).repeat: | i |
      offset := (from + i) % prg-size
      result[i] = (source.read --from=HEADER-SIZE + offset --to=HEADER-SIZE + offset + 1)[0]
    return result

  /**
  Reads the character bytes of the slot at $from to $to (0 to 32 KB).

  Bytes after the end of the character data are 0xff, the value of erased
    flash.
  */
  chr --from/int --to/int -> ByteArray:
    if not 0 <= from <= to <= SLOT-CHR-SIZE: throw "OUT_OF_RANGE"
    start := HEADER-SIZE + prg-size
    if to <= chr-size: return source.read --from=start + from --to=start + to
    result := ByteArray (to - from) --initial=0xff
    if from < chr-size: result.replace 0 (source.read --from=start + from --to=start + chr-size)
    return result
