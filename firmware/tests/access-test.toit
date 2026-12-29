// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import encoding.hex
import expect show *
import io show LITTLE-ENDIAN

import ..src.access
import ..src.store

VECTOR ::= "eeb52fd201905aa9f4d63577823d378e"

sign code/AccessCode session/AccessSession counter/int command/ByteArray -> ByteArray:
  number := ByteArray 4
  LITTLE-ENDIAN.put-uint32 number 0 counter
  return #[SIGNED] + number + (code.tag --challenge=session.challenge --counter=counter command) + command

main:
  // The code is made once and kept.
  records := MemoryRecords
  code := AccessCode.load records
  expect-equals 12 code.characters.size
  expect-equals 14 code.stringify.size
  expect-equals code.characters (AccessCode.load records).characters
  expect code.characters != (AccessCode.load MemoryRecords).characters
  expect-equals "0123-VWXY-Z012" (AccessCode.from-random #[0, 1, 2, 3, 27, 28, 29, 30, 31, 32, 33, 34]).stringify
  expect-throw "INVALID_ARGUMENT": AccessCode "K7QF9M2XP4T"
  expect-throw "INVALID_ARGUMENT": AccessCode "K7QF9M2XP4TO"

  // The same numbers are in the test of the app (app/test/cartridge_test.dart).
  fixed := AccessCode "K7QF9M2XP4TD"
  challenge := ByteArray 16: it
  expect-equals VECTOR (hex.encode (fixed.tag --challenge=challenge --counter=7 #[4, 3]))

  session := AccessSession fixed
  expect-equals 20 session.to-byte-array.size
  frame := sign fixed session 1 #[4, 3]
  expect (session.is-valid frame)
  expect-bytes-equal #[4, 3] (session.open frame)
  expect-bytes-equal session.challenge + #[1, 0, 0, 0] session.to-byte-array
  // The same command does not open a second time.
  expect-null (session.open frame)
  // Numbers may be left out, but not go back.
  expect-bytes-equal #[5, 3] (session.open (sign fixed session 9 #[5, 3]))
  expect-null (session.open (sign fixed session 8 #[5, 3]))

  // Any changed byte is noticed.
  frame = sign fixed session 10 #[4, 3]
  frame.size.repeat:
    changed := frame.copy
    changed[it] ^= 0x01
    expect-not (session.is-valid changed)
  expect (session.is-valid frame)

  // A recording is worth nothing on another connection, nor is another code.
  expect-not ((AccessSession fixed).is-valid frame)
  expect-not (session.is-valid (sign code session 11 #[4, 3]))
  // Unsigned and cut-off commands.
  expect-not (session.is-valid #[4, 3])
  expect-not (session.is-valid #[])
  expect-not (session.is-valid frame[..SIGNED-HEADER-SIZE])
  print "ok"
