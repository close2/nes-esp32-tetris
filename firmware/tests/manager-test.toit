// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import crypto.sha256 show sha256
import expect show *

import ..src.cartridge
import ..src.ines
import ..src.manager
import ..src.store
import .fake-loader

upload manager/Manager rom/ByteArray --slot/int --name/string="test" --hash/ByteArray=(sha256 rom) -> none:
  manager.begin-upload --slot=slot --size=rom.size --sha256=hash --name=name
  for at := 0; at < rom.size; at += 200:
    manager.receive --offset=at rom[at..min at + 200 rom.size]

expected-slot rom/ByteArray -> ByteArray:
  image := Image (BytesSource rom)
  return (image.prg --from=0 --to=32768) + (image.chr --from=0 --to=32768)

class FakeWriter implements LoaderWriter:
  written/ByteArray? := null
  write-loader source/Source [progress] -> none:
    written = source.read --from=0 --to=source.size
    progress.call 100

main:
  loader := FakeLoader
  loader.running = 0   // A game is running when we start.
  records := MemoryRecords
  writer := FakeWriter
  manager := Manager
      --cartridge=Cartridge loader
      --staging=MemoryStaging
      --directory=Directory records
      --loader-writer=writer
  changes := 0
  manager.on-change = :: changes++

  // First image: it is written, described, selected and started.
  tetris := make-rom --seed=1
  upload manager tetris --slot=1 --name="Tetris"
  expect-equals STATE-RECEIVING manager.state
  expect-equals tetris.size manager.received
  manager.commit
  expect-equals STATE-IDLE manager.state
  expect-null manager.last-error
  expect changes > 10
  expect-bytes-equal (expected-slot tetris) (loader.slot-content 1)
  info := manager.directory[1]
  expect-equals "Tetris" info.name
  expect-bytes-equal (sha256 tetris) info.sha256
  expect-equals 1 manager.directory.selected
  expect-equals 1 loader.selected
  expect-equals 1 loader.running
  expect-equals 0x10 loader.control
  expect-equals 0x10 loader.selected-control

  // Second image, without a mapper and with a 16 KB program.
  small := make-rom --prg-units=1 --chr-units=1 --mapper=0 --seed=2
  upload manager small --slot=7 --name="Small"
  manager.commit
  expect-bytes-equal (expected-slot small) (loader.slot-content 7)
  expect-bytes-equal (expected-slot tetris) (loader.slot-content 1)
  // The first image stays selected and runs again.
  expect-equals 1 loader.running

  manager.select 7
  expect-equals 7 loader.running
  expect-equals 0x03 loader.control
  expect-equals 7 loader.selected
  // The description survives a restart of the ESP32.
  expect-equals "Small" (Directory records)[7].name
  expect-equals 7 (Directory records).selected

  // Reading back gives the hash of the file.
  expect-bytes-equal (sha256 tetris) (manager.verify 1)
  expect-bytes-equal (sha256 small) (manager.verify 7)
  // A flipped bit in the flash is found.
  loader.flash[1][2 * 32768 + 5] ^= 0x40
  expect-throw "slot 1 does not hold the file it was written from": manager.verify 1
  expect-equals 7 loader.running

  // Writing over a used slot.
  other := make-rom --seed=3
  upload manager other --slot=1 --name="Other"
  manager.commit
  expect-bytes-equal (expected-slot other) (loader.slot-content 1)
  expect-bytes-equal (sha256 other) (manager.verify 1)

  // A damaged upload is refused before the cartridge is touched.
  before := loader.transactions
  upload manager tetris --slot=2 --hash=(sha256 other)
  expect-throw "the file was damaged on the way (SHA-256 differs)": manager.commit
  expect-equals before loader.transactions
  expect-equals STATE-IDLE manager.state
  expect-equals "the file was damaged on the way (SHA-256 differs)" manager.last-error
  expect-null manager.directory[2]

  // Files the cartridge cannot run.
  bad := make-rom --mapper=4
  upload manager bad --slot=2
  expect-throw "mapper 4 is not supported (only 0 and 1)": manager.commit
  expect-equals before loader.transactions

  // Pieces out of order.
  manager.begin-upload --slot=2 --size=tetris.size --sha256=(sha256 tetris) --name="x"
  expect-throw "expected the bytes from 0, got 200": manager.receive --offset=200 tetris[200..400]
  expect-throw "no upload was started": manager.commit

  // Slots that do not exist; slot 0 is the loader.
  expect-throw "slot 0 does not exist (1 to 14)": manager.select 0
  expect-throw "slot 15 does not exist (1 to 14)": manager.select 15
  expect-throw "slot 3 is empty": manager.select 3

  // The flash refuses a byte: the slot is not described, the old game runs again.
  loader.fail-next-write = true
  upload manager tetris --slot=4
  expect-throw "the flash did not take the data": manager.commit
  expect-null manager.directory[4]
  expect-equals 7 loader.running

  // The console is off.
  loader.powered = false
  upload manager tetris --slot=5
  expect-throw Cartridge.NO-ANSWER: manager.commit
  expect-throw Cartridge.NO-ANSWER: manager.select 1
  // Nothing was written, so everything is described as before.
  upload manager tetris --slot=7
  expect-throw Cartridge.NO-ANSWER: manager.commit
  expect-throw Cartridge.NO-ANSWER: manager.erase 7
  expect-throw Cartridge.NO-ANSWER: manager.erase 1
  expect-equals "Small" manager.directory[7].name
  expect-equals "Other" manager.directory[1].name
  expect-equals 7 manager.directory.selected
  loader.powered = true
  loader.attention false

  // Erasing the selected slot leaves the loader in charge.
  manager.erase 7
  expect-null manager.directory[7]
  expect-null manager.directory.selected
  expect-equals 0 loader.selected
  expect ((loader.slot-content 7).every: it == 0xff)
  expect-null loader.running
  manager.select 1
  expect-equals 1 loader.running

  // An upload can be given up.
  manager.begin-upload --slot=2 --size=tetris.size --sha256=(sha256 tetris) --name="x"
  manager.abort
  expect-equals STATE-IDLE manager.state
  expect-throw "no upload was started": manager.commit

  // Slot 0 takes a loader, which does not go through the console.
  expect-throw "a loader has 65536 bytes, not 100":
    manager.begin-upload --slot=0 --size=100 --sha256=(ByteArray 32) --name="loader"
  program := ByteArray LOADER-SIZE: it * 7
  before = loader.transactions
  manager.begin-upload --slot=0 --size=program.size --sha256=(sha256 program) --name="loader"
  for at := 0; at < program.size; at += 500:
    manager.receive --offset=at program[at..min at + 500 program.size]
  manager.commit
  expect-bytes-equal program writer.written
  expect-equals before loader.transactions
  expect-equals STATE-IDLE manager.state

  // A take-over that goes wrong is tried again.
  loader.deaf = 2
  manager.restart
  expect-equals 1 loader.running
  loader.deaf = 3
  expect-throw Cartridge.NO-ANSWER: manager.restart
  expect-equals 1 loader.running

  manager.restart
  expect-equals 1 loader.running

  test-selection-records
  test-damaged-start
  test-upload-among-other-requests
  print "ok"

new-manager loader/FakeLoader --records/Records=MemoryRecords -> Manager:
  return Manager --cartridge=(Cartridge loader) --staging=MemoryStaging --directory=(Directory records)

// The loader and the ESP32 each remember the selected slot.
test-selection-records:
  loader := FakeLoader
  manager := new-manager loader
  upload manager (make-rom --seed=1) --slot=1
  manager.commit
  upload manager (make-rom --seed=2 --mapper=0) --slot=2
  manager.commit
  expect-equals 1 loader.selected

  // The loader has another slot, as after a lost answer.
  loader.select-raw 3 --control=0  // Flash slot 3 is image slot 2.
  expect-equals 2 loader.selected
  manager.verify 2
  expect-equals 1 loader.selected
  expect-equals 0x10 loader.selected-control
  expect-equals 1 loader.running

  // Equal records are not written again: that would wear out the flash.
  selections := loader.selections
  manager.restart
  expect-equals selections loader.selections

  // An ESP32 that knows nothing about the cartridge. It shows empty slots, so
  // the console must not start one.
  manager = new-manager loader
  manager.restart
  expect-equals 0 loader.selected
  expect-null loader.running

// The loader cannot report a damaged START, and must not keep the console.
test-damaged-start:
  loader := FakeLoader
  manager := new-manager loader
  upload manager make-rom --slot=1
  loader.damaged-starts = 1
  manager.commit
  expect-equals 1 loader.running
  loader.damaged-starts = 2
  manager.restart
  expect-equals 1 loader.running
  loader.damaged-starts = 3
  expect-throw Cartridge.NOT-STARTED: manager.restart
  expect-null loader.running
  manager.restart
  expect-equals 1 loader.running

test-upload-among-other-requests:
  loader := FakeLoader
  manager := new-manager loader
  upload manager (make-rom --seed=1) --slot=1
  manager.commit

  rom := make-rom --seed=5
  begin := :: manager.begin-upload --slot=2 --size=rom.size --sha256=(sha256 rom) --name="x"
  half := rom.size / 2
  begin.call
  manager.receive --offset=0 rom[..half]
  // Neither a request nor one that fails ends the reception.
  manager.verify 1
  expect-equals STATE-RECEIVING manager.state
  expect-equals 50 manager.progress
  manager.restart
  manager.select 1
  expect-throw "slot 9 is empty": manager.select 9
  expect-equals STATE-RECEIVING manager.state
  // Data that arrive while a request runs count, and do not hide its state.
  arrived := false
  manager.on-change = ::
    if manager.state == STATE-VERIFYING and not arrived:
      arrived = true
      manager.receive --offset=half rom[half..]
      expect-equals STATE-VERIFYING manager.state
  manager.verify 1
  manager.on-change = null
  expect arrived
  expect-equals STATE-RECEIVING manager.state
  expect-equals rom.size manager.received
  manager.commit
  expect-equals STATE-IDLE manager.state
  expect-bytes-equal (sha256 rom) (manager.verify 2)

  // A wrong piece ends it, and so does a new upload that is refused.
  begin.call
  expect-throw "expected the bytes from 0, got 7": manager.receive --offset=7 rom[..9]
  expect-equals STATE-IDLE manager.state
  expect-throw "no upload was started": manager.receive --offset=0 rom[..9]
  begin.call
  expect-throw "slot 15 does not exist (1 to 14)":
    manager.begin-upload --slot=15 --size=rom.size --sha256=(sha256 rom) --name="x"
  expect-equals STATE-IDLE manager.state
  expect-throw "no upload was started": manager.commit
  // A commit that comes too early.
  begin.call
  expect-throw "only 0 of $rom.size bytes arrived": manager.commit
  expect-equals STATE-IDLE manager.state
