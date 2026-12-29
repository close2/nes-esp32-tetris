// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import crypto.sha256 show sha256
import expect show *
import io show LITTLE-ENDIAN

import ..src.ble-service
import ..src.cartridge
import ..src.manager
import ..src.store
import .fake-loader

main:
  loader := FakeLoader
  manager := Manager
      --cartridge=Cartridge loader
      --staging=MemoryStaging
      --directory=Directory MemoryRecords
  commands := Commands manager

  expect-bytes-equal #[3, 0] (commands.describe 3)
  expect-bytes-equal #[99, 0] (commands.describe 99)

  rom := make-rom
  begin := ByteArray 6
  begin[0] = BLE-BEGIN
  begin[1] = 3
  LITTLE-ENDIAN.put-uint32 begin 2 rom.size
  commands.run begin + (sha256 rom) + "Tetris (training)".to-byte-array
  for at := 0; at < rom.size; at += 240:
    piece := ByteArray 4
    LITTLE-ENDIAN.put-uint32 piece 0 at
    commands.data piece + rom[at..min at + 240 rom.size]
  status := commands.status --last-op=BLE-BEGIN --result=RESULT-OK --count=257
  expect-bytes-equal #[BLE-PROTOCOL-VERSION, STATE-RECEIVING, 100, 0, BLE-BEGIN, RESULT-OK, 1] status[..7]
  expect-equals rom.size (LITTLE-ENDIAN.uint32 status 7)
  expect-equals 11 status.size

  commands.run #[BLE-COMMIT]
  expect-equals 3 loader.running
  description := commands.describe 3
  expect-bytes-equal #[3, 1, 0x10, 32, 16] description[..5]
  expect-bytes-equal (sha256 rom) description[5..37]
  expect-equals "Tetris (training)" description[37..].to-string

  commands.run #[BLE-VERIFY, 3]
  commands.run #[BLE-RESTART]
  expect-throw "slot 4 is empty": commands.run #[BLE-SELECT, 4]
  status = commands.status --last-op=BLE-SELECT --result=RESULT-FAILED --count=2
  expect-equals 3 status[3]
  expect-equals "slot 4 is empty" status[11..].to-string

  commands.run #[BLE-ERASE, 3]
  expect-bytes-equal #[3, 0] (commands.describe 3)
  expect-throw "unknown command 77": commands.run #[77]
  expect-throw "short command": commands.run #[BLE-SELECT]
  expect-throw "empty command": commands.run #[]
  expect-throw "short data": commands.data #[1, 2]
  print "ok"
