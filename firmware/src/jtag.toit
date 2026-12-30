// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
Programs the mapper chip (the CPLD) from the ESP32, so that no JTAG adapter
  is needed.

The chip is programmed through its JTAG port: four lines on which bits are
  shifted into and out of the chip. What has to be shifted is in an SVF file
  (hardware/cpld/mapper.svf), a text file with one step per statement:

```
SIR 10 TDI (059);
SDR 32 TDI (ffffffff) TDO (0150403f) MASK (ffffffff);
RUNTEST IDLE 30E-3 SEC;
```

$SvfPlayer reads such a file and does what it says. It knows the statements
  that programming files for the ATF1504AS use, and refuses the others.

While the chip is programmed its pins are off, so a running game stops.
*/

import gpio

import .ines
import .manager

/** The four lines of a JTAG port. */
interface JtagPort:
  /**
  One clock cycle with the given levels on TMS and TDI.

  Returns the level of TDO before the clock rises.
  */
  clock --tms/int --tdi/int -> int
  /** Waits, with the clock low. */
  wait --ms/int -> none

class GpioJtag implements JtagPort:
  tck_/gpio.Pin
  tms_/gpio.Pin
  tdi_/gpio.Pin
  tdo_/gpio.Pin

  constructor --tck/int --tms/int --tdi/int --tdo/int:
    tck_ = gpio.Pin tck --output --value=0
    tms_ = gpio.Pin tms --output --value=1
    tdi_ = gpio.Pin tdi --output --value=1
    tdo_ = gpio.Pin tdo --input

  clock --tms/int --tdi/int -> int:
    tms_.set tms
    tdi_.set tdi
    // The chip changes TDO when the clock falls, so the level of the last
    // cycle is still there.
    result := tdo_.get
    tck_.set 1
    tck_.set 0
    return result

  wait --ms/int -> none:
    sleep --ms=ms

  close -> none:
    tck_.close
    tms_.close
    tdi_.close
    tdo_.close

/**
The state machine every JTAG chip has, as far as SVF files need it: it rests
  in "reset" or "idle" and shifts the instruction or the data register.
*/
class Tap:
  port_/JtagPort
  // Whether the chip is in Test-Logic-Reset; otherwise in Run-Test/Idle.
  in-reset_/bool := true

  constructor .port_:
    reset

  /** Brings the chip to Test-Logic-Reset from any state. */
  reset -> none:
    5.repeat: port_.clock --tms=1 --tdi=1
    in-reset_ = true

  idle -> none:
    port_.clock --tms=0 --tdi=1
    in-reset_ = false

  /**
  Shifts the $count bits of $out through the instruction register
    ($instruction true) or the data register, lowest bit of out[0] first.

  Returns the bits that came out, in the same order.
  */
  shift count/int out/ByteArray --instruction/bool -> ByteArray:
    if in-reset_: idle
    // Select-DR-Scan, for an instruction on to Select-IR-Scan, Capture, Shift.
    port_.clock --tms=1 --tdi=1
    if instruction: port_.clock --tms=1 --tdi=1
    port_.clock --tms=0 --tdi=1
    port_.clock --tms=0 --tdi=1
    result := ByteArray (count + 7) / 8
    count.repeat: | i |
      bit := (out[i >> 3] >> (i & 7)) & 1
      // The last bit leaves the shift state.
      if (port_.clock --tms=(i == count - 1 ? 1 : 0) --tdi=bit) != 0:
        result[i >> 3] |= 1 << (i & 7)
    // Update, then Run-Test/Idle.
    port_.clock --tms=1 --tdi=1
    port_.clock --tms=0 --tdi=1
    return result

/** Plays an SVF file into a chip. */
class SvfPlayer:
  port_/JtagPort
  // Null while the file is only checked.
  tap_/Tap? := null

  constructor .port_:

  /**
  Does what the SVF file in $source says. Calls $progress with a number
    from 0 to 100.

  Throws a string if the file has a statement this player does not know, or
    if the chip answers a check in the file wrongly.

  Reads the whole file before it touches the chip: one of the first statements
    erases the chip, and a mistake further down would leave it empty.
  */
  play source/Source [progress] -> none:
    tap_ = null
    read_ source: progress.call it / 10
    tap_ = Tap port_
    read_ source: progress.call 10 + it * 9 / 10

  read_ source/Source [progress] -> none:
    statement := ByteArray 4096
    size := 0
    in-comment := false
    slash := false  // The last character was a slash that may start a comment.
    for from := 0; from < source.size; from += 512:
      chunk := source.read --from=from --to=(min from + 512 source.size)
      chunk.do: | c/int |
        if in-comment:
          if c == '\n': in-comment = false
        else if c == '!' or (c == '/' and slash):
          in-comment = true
          slash = false
        else if c == '/':
          slash = true
        else if c == ';':
          run_ statement[..size].to-string
          size = 0
        else:
          if size + 2 > statement.size: throw "not an SVF file: a statement without end"
          if slash: statement[size++] = '/'
          slash = false
          statement[size++] = c
      progress.call (from + chunk.size) * 100 / source.size
      // Other tasks want to run too.
      yield
    if (words_ statement[..size].to-string).size != 0: throw "the SVF file ends inside a statement"

  run_ statement/string -> none:
    words := words_ statement
    if words.is-empty: return
    command := words[0]
    if command == "SIR" or command == "SDR":
      scan_ words --instruction=(command == "SIR")
    else if command == "RUNTEST":
      run-test_ words
    else if command == "STATE":
      if words.size != 2 or (words[1] != "RESET" and words[1] != "IDLE"): refuse_ statement
      if not tap_: return
      if words[1] == "RESET": tap_.reset
      else: tap_.idle
    else if command == "ENDIR" or command == "ENDDR":
      // Scans end in idle here.
      if words.size != 2 or words[1] != "IDLE": refuse_ statement
    else if command == "HIR" or command == "HDR" or command == "TIR" or command == "TDR":
      // Bits for other chips in the same chain. There are none on this board.
      if words.size != 2 or words[1] != "0": refuse_ statement
    else if command == "TRST":
      if words.size != 2 or (words[1] != "ABSENT" and words[1] != "OFF"): refuse_ statement
    else if command == "FREQUENCY":
      // The fastest clock allowed. This player is far slower than any chip.
    else:
      refuse_ statement

  refuse_ statement/string -> none:
    throw "the SVF file has a statement this program does not know: $statement.trim"

  scan_ words/List --instruction/bool -> none:
    if words.size < 2 or words.size % 2 != 0: throw "incomplete SVF statement"
    count := int.parse words[1] --if-error=: throw "bad length in an SVF statement: $words[1]"
    if not 0 < count <= 8 * 4096: throw "bad length in an SVF statement: $words[1]"
    out/ByteArray? := null
    expected/ByteArray? := null
    mask/ByteArray? := null
    for i := 2; i + 1 < words.size; i += 2:
      bits := bits_ words[i + 1] count
      name := words[i]
      if name == "TDI": out = bits
      else if name == "TDO": expected = bits
      else if name == "MASK": mask = bits
      else if name != "SMASK": throw "unknown part of an SVF statement: $name"
    if not out: throw "SVF statement without TDI"
    if not tap_: return
    got := tap_.shift count out --instruction=instruction
    if not expected: return
    got.size.repeat:
      care := mask ? mask[it] : 0xff
      if (got[it] ^ expected[it]) & care != 0:
        throw "the mapper chip answered $(hex_ got count), not $(hex_ expected count)"

  // "RUNTEST IDLE 30E-3 SEC" or "RUNTEST 100 TCK".
  run-test_ words/List -> none:
    at := 1
    if words.size > at and words[at] == "IDLE": at++
    if words.size != at + 2: refuse_ (words.join " ")
    ms := 0
    clocks := 0
    if words[at + 1] == "SEC":
      seconds := float.parse words[at] --if-error=: refuse_ (words.join " ")
      ms = (seconds * 1000).ceil.to-int
    else if words[at + 1] == "TCK":
      clocks = int.parse words[at] --if-error=: refuse_ (words.join " ")
    else:
      refuse_ (words.join " ")
    if not tap_: return
    tap_.idle
    if ms > 0: port_.wait --ms=ms
    clocks.repeat: port_.clock --tms=0 --tdi=1

  // Splits at white space; the text in parentheses is one word, without
  // the white space in it.
  static words_ statement/string -> List:
    result := []
    word := ""
    in-parentheses := false
    statement.to-byte-array.do: | c/int |
      space := c == ' ' or c == '\n' or c == '\r' or c == '\t'
      if c == '(' or c == ')' or (space and not in-parentheses):
        if word != "" or c == ')': result.add word
        word = ""
        in-parentheses = c == '('
      else if not space:
        word += string.from-rune c
    if word != "": result.add word
    return result

  // The hexadecimal number in $text as $count bits, lowest byte first.
  static bits_ text/string count/int -> ByteArray:
    result := ByteArray (count + 7) / 8
    text.size.repeat: | i |
      digit := hex-digit_ text[text.size - 1 - i]
      at := i >> 1
      if at < result.size: result[at] |= digit << ((i & 1) * 4)
      else if digit != 0: throw "an SVF statement has more bits than it says"
    if count & 7 != 0 and result.last >> (count & 7) != 0:
      throw "an SVF statement has more bits than it says"
    return result

  static hex-digit_ c/int -> int:
    if '0' <= c <= '9': return c - '0'
    if 'a' <= c <= 'f': return c - 'a' + 10
    if 'A' <= c <= 'F': return c - 'A' + 10
    throw "not a hexadecimal number in an SVF statement"

  static hex_ bits/ByteArray count/int -> string:
    result := ""
    bits.size.repeat: result = "$(%02x bits[it])$result"
    return result

/** Programs the mapper chip with the SVF file the app sent. */
class JtagLogicWriter implements LogicWriter:
  port_/JtagPort

  constructor .port_:

  write-logic source/Source [progress] -> none:
    try:
      (SvfPlayer port_).play source progress
    finally:
      // Whatever happened, the chip leaves its programming mode.
      Tap port_
