// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
What the ESP32 keeps in its own flash: the file that is being received, and
  a description of the image in every slot.
*/

import system.storage

import .ines

/**
The size of the staging area. A game image has at most $MAX-FILE-SIZE bytes;
  the program of the mapper chip is a text file of about 100 KB.
*/
STAGING-SIZE ::= 128 * 1024

/** The place for one received file, until it is written to the cartridge. */
interface Staging extends Source:
  capacity -> int
  /** Erases the area and gives it the size of the file to come. */
  reset size/int -> none
  write --at/int data/ByteArray -> none

class MemoryStaging implements Staging:
  bytes_/ByteArray := #[]
  capacity/int
  constructor --.capacity=STAGING-SIZE:
  size -> int: return bytes_.size
  reset size/int -> none:
    if size > capacity: throw "OUT_OF_RANGE"
    bytes_ = ByteArray size --initial=0xff
  write --at/int data/ByteArray -> none: bytes_.replace at data
  read --from/int --to/int -> ByteArray: return bytes_[from..to]

/** A staging area in the flash of the ESP32, so a file does not need 64 KB of RAM. */
class FlashStaging implements Staging:
  region_/storage.Region
  size_/int := 0

  constructor path/string="nes-esp32-tetris/staging":
    region_ = storage.Region.open --flash path --capacity=STAGING-SIZE

  capacity -> int: return STAGING-SIZE
  size -> int: return size_

  reset size/int -> none:
    if size > capacity: throw "OUT_OF_RANGE"
    region_.erase
    size_ = size

  write --at/int data/ByteArray -> none:
    region_.write --at=at data

  read --from/int --to/int -> ByteArray:
    return region_.read --from=from --to=to

/** A small key-value store. */
interface Records:
  get key/string -> any
  set key/string value/any -> none
  remove key/string -> none

class MemoryRecords implements Records:
  map_/Map ::= {:}
  get key/string -> any: return map_.get key
  set key/string value/any -> none: map_[key] = value
  remove key/string -> none: map_.remove key

class FlashRecords implements Records:
  bucket_/storage.Bucket
  constructor path/string="nes-esp32-tetris/slots":
    bucket_ = storage.Bucket.open --flash path
  get key/string -> any: return bucket_.get key
  set key/string value/any -> none: bucket_[key] = value
  remove key/string -> none: bucket_.remove key

/** The description of the image in a slot. */
class SlotInfo:
  name/string
  /** The SHA-256 of the file. */
  sha256/ByteArray
  /** The 16 bytes of the file's iNES header. */
  header/ByteArray
  prg-size/int
  chr-size/int
  /** The start value of the mapper's control register, see $Image.control. */
  control/int

  constructor --.name --.sha256 --.header --.prg-size --.chr-size --.control:

  constructor.from-map map/Map:
    name = map["name"]
    sha256 = map["sha256"]
    header = map["header"]
    prg-size = map["prg"]
    chr-size = map["chr"]
    control = map["control"]

  file-size -> int: return HEADER-SIZE + prg-size + chr-size

  to-map -> Map:
    return {
      "name": name, "sha256": sha256, "header": header,
      "prg": prg-size, "chr": chr-size, "control": control,
    }

/** The descriptions of all slots, and which slot starts with the console. */
class Directory:
  static SLOTS ::= 14
  records_/Records

  constructor .records_:

  operator [] slot/int -> SlotInfo?:
    map := records_.get "slot-$slot"
    return map ? SlotInfo.from-map map : null

  operator []= slot/int info/SlotInfo -> none:
    records_.set "slot-$slot" info.to-map

  remove slot/int -> none:
    records_.remove "slot-$slot"
    if selected == slot: records_.remove "selected"

  /** The slot that starts with the console, or null if none was chosen. */
  selected -> int?:
    return records_.get "selected"

  selected= slot/int -> none:
    records_.set "selected" slot
