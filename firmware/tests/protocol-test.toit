// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import expect show *

import ..src.protocol

main:
  // Check values of the two CRCs for the ASCII digits 1 to 9.
  digits := "123456789".to-byte-array
  expect-equals 0xfb (crc8 digits)
  // A frame of zeros is not a command.
  expect (crc8 (ByteArray 6)) != 0
  expect-equals 0x29b1 (crc16 digits)
  // The CRC-16 can be computed in pieces.
  expect-equals 0x29b1 (crc16 digits[4..] --seed=(crc16 digits[..4]))

  bytes := encode-command COMMAND-WRITE --sequence=7 --a=(slot-argument --target=TARGET-CHR --slot=3) --b=0x12 --c=0x34 #[1, 2, 3]
  expect-bytes-equal #[COMMAND-WRITE, 7, 0x83, 0x12, 0x34, 3, 1, 2, 3] bytes[..9]
  expect-equals 10 bytes.size
  expect-equals bytes[9] (crc8 bytes --to=9)
  expect-throw "OUT_OF_RANGE": encode-command COMMAND-WRITE --sequence=0 (ByteArray 57)
  expect (encode-command COMMAND-WRITE --sequence=0 (ByteArray 56)).size <= MAX-TRANSACTION

  report := Report.decode (encode-report --sequence=7 --status=STATUS-FLASH --flags=1 #[9, 8])
  expect-equals 7 report.sequence
  expect-equals STATUS-FLASH report.status
  expect-bytes-equal #[9, 8] report.data
  // A console that is off sends nothing that looks like a report.
  expect-null (Report.decode (ByteArray 64))
  expect-null (Report.decode (ByteArray 64 --initial=0xff))
  expect-null (Report.decode #[])
  print "ok"
