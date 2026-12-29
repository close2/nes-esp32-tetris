// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import expect show *

import ..src.bench
import ..src.ines
import ..src.manager

/**
A cartridge on the bench: the slot register of the mapper in loader mode and
  a flash chip that follows the command sequences of the SST39SF040.
*/
class FakeBench implements CpuBus:
  flash/ByteArray ::= ByteArray 16 * 32768 --initial=0x00  // Not erased.
  running/bool := false
  enabled/bool := false
  shift_/int := 0
  count_/int := 0
  register/int := 0
  history_/List := []
  writes-while-off/int := 0

  console-runs -> bool: return running
  on -> none: enabled = true
  off -> none: enabled = false

  write address/int value/int -> none:
    if not enabled:
      writes-while-off++
      return
    if address < 0x8000: return
    // The mapper sees every write.
    if value & 0x80 != 0:
      shift_ = 0
      count_ = 0
    else:
      shift_ |= (value & 1) << count_
      count_++
      if count_ == 5:
        if address >= 0xe000: register = shift_
        shift_ = 0
        count_ = 0
    // The flash only with the write enable bit.
    if register & 0x10 == 0: return
    low := address & 0x7fff
    slot := register & 0x0f
    history_.add [low, value]
    if history_.size >= 3:
      a := history_[history_.size - 3]
      b := history_[history_.size - 2]
      unlocked := a[0] == 0x5555 and a[1] == 0xaa and b[0] == 0x2aaa and b[1] == 0x55
      if history_.size >= 4:
        c := history_[history_.size - 4]
        d := history_[history_.size - 3]
        e := history_[history_.size - 2]
        // Byte program: the fourth write of the sequence carries the data.
        if c[0] == 0x5555 and c[1] == 0xaa and d[0] == 0x2aaa and d[1] == 0x55 and e[0] == 0x5555 and e[1] == 0xa0:
          flash[slot * 32768 + low] &= value
          history_ = []
          return
      if history_.size >= 6 and unlocked and value == 0x30:
        x := history_[history_.size - 6]
        y := history_[history_.size - 5]
        z := history_[history_.size - 4]
        if x[0] == 0x5555 and x[1] == 0xaa and y[0] == 0x2aaa and y[1] == 0x55 and z[0] == 0x5555 and z[1] == 0x80:
          from := slot * 32768 + (low & 0x7000)
          flash.fill --from=from --to=from + 4096 0xff
          history_ = []

main:
  bench := FakeBench
  writer := BenchWriter bench
  program := ByteArray LOADER-SIZE: (it * 31 + (it >> 8)) & 0xff
  program.fill --from=5000 --to=6000 0xff
  // Other slots must stay as they are.
  bench.flash.fill --from=LOADER-SIZE 0x5a

  bench.running = true
  expect-throw "the cartridge is in a console: take it out first":
    writer.write-loader (BytesSource program): null
  expect-not bench.enabled

  bench.running = false
  last := 0
  writer.write-loader (BytesSource program): last = it
  expect-equals 100 last
  expect-bytes-equal program bench.flash[..LOADER-SIZE]
  expect (bench.flash[LOADER-SIZE..].every: it == 0x5a)
  // The write enable is taken back, the outputs are off again.
  expect-equals 0 bench.register
  expect-not bench.enabled
  expect-equals 0 bench.writes-while-off

  expect-throw "a loader has 65536 bytes": writer.write-loader (BytesSource (ByteArray 10)): null
  print "ok"
