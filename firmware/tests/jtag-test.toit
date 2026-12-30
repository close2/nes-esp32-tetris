// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import crypto.sha256 show sha256
import expect show *
import host.file

import ..src.ines
import ..src.jtag
import ..src.manager
import ..src.cartridge
import ..src.store
import .fake-loader

/**
The JTAG port of an ATF1504AS, at the level of its four pins: the state
  machine of the JTAG standard, a 10-bit instruction register, and the
  instructions that programming uses (as documented by the prjbureau project).

The data register is as long as the bits that are shifted.
*/
class FakeChip implements JtagPort:
  static IDCODE ::= 0x059
  static CONFIG ::= 0x280
  static READ ::= 0x28c
  static DATA ::= 0x290
  static PROGRAM-ERASE ::= 0x29e
  static ADDRESS ::= 0x2a1
  static LATCH-ERASE ::= 0x2b3

  // The sixteen states, numbered so that the table below is short.
  static RESET ::= 0
  static IDLE ::= 1
  static SELECT-DR ::= 2
  static CAPTURE-DR ::= 3
  static SHIFT-DR ::= 4
  static EXIT1-DR ::= 5
  static PAUSE-DR ::= 6
  static EXIT2-DR ::= 7
  static UPDATE-DR ::= 8
  static SELECT-IR ::= 9
  // The instruction states follow in the same order.
  static NEXT ::= [
    [IDLE, RESET], [IDLE, SELECT-DR],
    [CAPTURE-DR, SELECT-IR], [SHIFT-DR, EXIT1-DR], [SHIFT-DR, EXIT1-DR], [PAUSE-DR, UPDATE-DR],
    [PAUSE-DR, EXIT2-DR], [SHIFT-DR, UPDATE-DR], [IDLE, SELECT-DR],
    [CAPTURE-DR + 7, RESET], [SHIFT-DR + 7, EXIT1-DR + 7], [SHIFT-DR + 7, EXIT1-DR + 7],
    [PAUSE-DR + 7, UPDATE-DR + 7], [PAUSE-DR + 7, EXIT2-DR + 7], [SHIFT-DR + 7, UPDATE-DR + 7],
    [IDLE, SELECT-DR],
  ]

  idcode/int := 0x0150403f
  /** The bit of this number is stuck at zero in every row, to break the chip. */
  stuck-bit/int? := null

  state/int := PAUSE-DR  // Anything: the player must not rely on it.
  instruction/int := IDCODE
  /** The instructions in the order they arrived. */
  instructions/List ::= []
  enabled/bool := false
  address/int := 0
  data/List := []
  latch/List := []
  /** Address to list of bits. */
  rows/Map ::= {:}
  erased/int := 0
  waited-ms/int := 0
  clocks/int := 0

  // The bits that leave the register, and those that arrived.
  out_/List := []
  in_/List := []
  tdo_/int := 1

  clock --tms/int --tdi/int -> int:
    result := tdo_
    clocks++
    if state == CAPTURE-DR:
      if instruction == IDCODE: out_ = List 32: (idcode >> it) & 1
      else if instruction & 0x3fc == DATA: out_ = latch.copy
      else: out_ = []
      in_ = []
    else if state == CAPTURE-DR + 7:
      out_ = [1, 0]
      in_ = []
    else if state == SHIFT-DR or state == SHIFT-DR + 7:
      in_.add tdi
      if not out_.is-empty: out_ = out_[1..]
    else if state == UPDATE-DR + 7:
      expect-equals 10 in_.size
      previous := instruction
      instruction = 0
      in_.size.repeat: instruction |= in_[it] << it
      instructions.add instruction
      if instruction == READ:
        latch = (rows.get address) or []
      else if instruction == PROGRAM-ERASE:
        expect enabled
        if previous == LATCH-ERASE:
          rows.clear
          erased++
        else:
          expect-equals DATA (previous & 0x3fc)
          row := data.copy
          if stuck-bit and stuck-bit < row.size: row[stuck-bit] = 0
          rows[address] = row
    else if state == UPDATE-DR:
      value := 0
      in_.size.repeat: value |= in_[it] << it
      if instruction == CONFIG: enabled = value != 0
      else if instruction == ADDRESS: address = value
      else if instruction & 0x3fc == DATA: data = in_.copy
    tdo_ = out_.is-empty ? 0 : out_[0]
    state = NEXT[state][tms]
    return result

  wait --ms/int -> none:
    expect-equals IDLE state
    waited-ms += ms

play text/string chip/FakeChip -> none:
  (SvfPlayer chip).play (BytesSource text.to-byte-array): null

main args:
  // The bits arrive in the right order.
  chip := FakeChip
  play "SIR 10 TDI (2a1);\nSDR 11 TDI (40d);" chip
  expect-equals [0x2a1] chip.instructions
  expect-equals 0x40d chip.address
  expect-equals FakeChip.IDLE chip.state

  // A check passes and fails. The identification is not symmetric, so this
  // also tells that the answer is read in the right order.
  check ::= """
      // A comment; with a semicolon
      STATE RESET;
      SIR 10 TDI (059);  ! another comment
      SDR 32 TDI (ffffffff)
      \tTDO (0150403f)
      \tMASK (ffffffff);
      """
  play check chip
  chip.idcode = 0x0150303f
  expect-throw "the mapper chip answered 0150303f, not 0150403f": play check chip
  // The mask says which bits count.
  play (check.replace "MASK (ffffffff)" "MASK (ffff0fff)") chip
  // A chip that is not there: the line reads zero.
  chip.idcode = 0
  expect-throw "the mapper chip answered 00000000, not 0150403f": play check chip

  // Waiting and counting clocks.
  chip = FakeChip
  play "RUNTEST IDLE 30E-3 SEC; RUNTEST IDLE 210E-3 SEC; RUNTEST 1 SEC;" chip
  expect-equals 1240 chip.waited-ms
  before := chip.clocks
  play "RUNTEST 100 TCK;" chip
  expect chip.clocks - before >= 100

  expect-throw "the SVF file has a statement this program does not know: PIO (HLX)":
    play "PIO (HLX);" chip
  expect-throw "the SVF file has a statement this program does not know: HIR 8 TDI (ff)":
    play "HIR 8 TDI (ff);" chip
  expect-throw "the SVF file ends inside a statement": play "SIR 10 TDI (059)" chip
  expect-throw "an SVF statement has more bits than it says": play "SIR 10 TDI (459);" chip

  // A file with a mistake further down does not reach the chip.
  ["PIO (HLX);", "SDR 8 TDI (1g);", "SDR 8;", "SDR x TDI (0);", "SDR 8 TDO (0);", "RUNTEST x SEC;", "STATE PAUSE;"].do:
    chip = FakeChip
    expect-throw-any: play "SIR 10 TDI (280); SDR 10 TDI (1b9); $it" chip
    expect-equals 0 chip.clocks

  // The real file.
  svf := file.read-contents args[0]
  chip = FakeChip
  steps := []
  (SvfPlayer chip).play (BytesSource svf): steps.add it
  expect-equals 100 steps.last
  expect chip.enabled == false
  expect-equals 1 chip.erased
  expect-equals 216 chip.rows.size
  // Erasing, and programming and reading back every row.
  expect chip.waited-ms >= 210 + 216 * 30 + 216 * 20
  // Not everything is ones: the rows hold a design.
  zeros := 0
  chip.rows.do --values: | row/List | zeros += (row.filter: it == 0).size
  expect zeros > 1000
  print "mapper.svf: $chip.rows.size rows, $zeros zero bits, $chip.clocks clocks, $(chip.waited-ms) ms of waiting"

  // A chip that does not keep a bit fails the read-back in the file.
  chip = FakeChip
  chip.stuck-bit = 3
  error := catch: (SvfPlayer chip).play (BytesSource svf): null
  expect (error is string and error.starts-with "the mapper chip answered")

  // Through the manager, as the app sends it.
  chip = FakeChip
  manager := Manager
      --cartridge=Cartridge FakeLoader
      --staging=MemoryStaging
      --directory=Directory MemoryRecords
      --logic-writer=JtagLogicWriter chip
  hash := sha svf
  manager.begin-upload --slot=LOGIC-SLOT --size=svf.size --sha256=hash --name="mapper.svf"
  for at := 0; at < svf.size; at += 500:
    manager.receive --offset=at svf[at..min at + 500 svf.size]
  manager.commit
  expect-equals 216 chip.rows.size
  expect-equals STATE-IDLE manager.state
  expect-equals FakeChip.RESET chip.state

  without := Manager
      --cartridge=Cartridge FakeLoader
      --staging=MemoryStaging
      --directory=Directory MemoryRecords
  expect-throw "this cartridge cannot program its mapper chip":
    without.begin-upload --slot=LOGIC-SLOT --size=svf.size --sha256=hash --name="mapper.svf"
  print "ok"

sha bytes/ByteArray -> ByteArray:
  return sha256 bytes

expect-throw-any [block]:
  expect-not-null (catch block)
