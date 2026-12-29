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
  // Past the end of the character data the slot stays erased.
  tail := image.chr --from=16384 - 2 --to=16384 + 2
  expect-bytes-equal (rom[16 + 32768 + 16382..] + #[0xff, 0xff]) tail
  expect-bytes-equal #[0xff, 0xff] (image.chr --from=20000 --to=20002)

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
  print "ok"
