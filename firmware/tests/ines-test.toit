// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import expect show *

import ..src.ines
import .fake-loader

main:
  rom := make-rom
  image := Image (BytesSource rom)
  expect-equals 32768 image.prg-size
  expect-equals 16384 image.chr-size
  expect-equals 1 image.mapper
  expect-equals 0x10 image.control
  expect-equals rom.size image.file-size
  expect-bytes-equal rom[16..16 + 100] (image.prg --from=0 --to=100)
  expect-bytes-equal rom[16 + 32768..16 + 32768 + 56] (image.chr --from=0 --to=56)
  // The character data repeat, as on a board that leaves address lines open.
  tail := image.chr --from=16384 - 2 --to=16384 + 2
  expect-bytes-equal (rom[16 + 32768 + 16382..] + rom[16 + 32768..][..2]) tail
  expect-bytes-equal (image.chr --from=0 --to=16384) (image.chr --from=16384 --to=32768)
  eight := Image (BytesSource (make-rom --chr-units=1))
  whole := eight.chr --from=0 --to=32768
  4.repeat: expect-bytes-equal (eight.chr --from=0 --to=8192) whole[it * 8192..(it + 1) * 8192]
  // 24 KB cannot repeat: the rest stays erased.
  odd-rom := make-rom --chr-units=3
  odd := Image (BytesSource odd-rom)
  expect-bytes-equal (odd-rom[odd-rom.size - 2..] + #[0xff, 0xff]) (odd.chr --from=24576 - 2 --to=24576 + 2)
  expect-bytes-equal #[0xff, 0xff] (odd.chr --from=30000 --to=30002)

  // A 16 KB program appears twice.
  small := make-rom --prg-units=1 --chr-units=1 --mapper=0 --flags6=1
  image = Image (BytesSource small)
  expect-equals 0 image.mapper
  expect-equals 0x02 image.control  // Vertical mirroring from the header.
  expect-bytes-equal small[16..16 + 8] (image.prg --from=16384 --to=16384 + 8)
  expect-bytes-equal (small[16 + 16382..16 + 16384] + small[16..18]) (image.prg --from=16382 --to=16386)
  expect-equals 0x03 (Image (BytesSource (make-rom --mapper=0))).control

  expect-throw "not an iNES file: too short": Image (BytesSource #[1, 2, 3])
  expect-throw "not an iNES file: wrong signature": Image (BytesSource (ByteArray 100))
  expect-throw "mapper 4 is not supported (only 0 and 1)": Image (BytesSource (make-rom --mapper=4))
  expect-throw "program size 64 KB is not supported (16 or 32 KB)":
    Image (BytesSource (make-rom --prg-units=4))
  expect-throw "character size 64 KB is not supported (at most 32 KB)":
    Image (BytesSource (make-rom --chr-units=8))
  expect-throw "games with character RAM are not supported":
    Image (BytesSource (make-rom --chr-units=0))
  expect-throw "files with a trainer are not supported":
    Image (BytesSource (make-rom --flags6=4))
  expect-throw "file is shorter than its header says":
    Image (BytesSource rom[..rom.size - 1])
  expect-throw "file is longer than its header says":
    Image (BytesSource rom + #[0])

  // An old tool wrote its name over the bytes from 7 on.
  dirty := rom.copy
  dirty.replace 7 "DiskDude!".to-byte-array
  expect-equals 1 (Image (BytesSource dirty)).mapper
  expect-throw "mapper 65 is not supported (only 0 and 1)": Image (BytesSource (make-rom --mapper=65))
  // NES 2.0 has more bits for the mapper and the sizes.
  new-rom := make-rom
  new-rom[7] = 0x08
  new-rom[12] = 1  // PAL. In an old header this would be dirt.
  expect-equals 1 (Image (BytesSource new-rom)).mapper
  new-rom[8] = 0x50  // A variant of the mapper.
  expect-equals 1 (Image (BytesSource new-rom)).mapper
  new-rom[8] = 0x01
  expect-throw "mapper 257 is not supported (only 0 and 1)": Image (BytesSource new-rom)
  new-rom[8] = 0
  new-rom[9] = 0x10
  expect-throw "the game is too large for a slot": Image (BytesSource new-rom)
  print "ok"
