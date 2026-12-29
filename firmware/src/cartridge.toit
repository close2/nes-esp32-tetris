// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import crypto.sha256 show Sha256

import .ines
import .link
import .protocol

/** What the loader says about itself after it took over the console. */
class LoaderInfo:
  /** The version of the loader program. */
  version/int
  /** The slot the loader starts when the console is switched on. */
  selected-slot/int

  constructor --.version --.selected-slot:

/**
The cartridge as the ESP32 sees it: flash memory that only the loader on the
  NES can reach.

Every method except $take-over needs a loader that waits for commands, which
  is the case between $take-over and $start.
*/
class Cartridge:
  static TIMEOUT ::= Duration --s=3
  static NO-ANSWER ::= "the loader does not answer (console off, or no loader in slot 0)"

  link_/Link
  sequence_/int := 0
  /** The sequence number of the command whose report has not come yet. */
  pending_/int? := null

  constructor .link_:

  /**
  Ends the running game and waits for the loader.

  Throws $NO-ANSWER if the loader does not come.
  */
  take-over -> LoaderInfo:
    pending_ = null
    link_.attention true
    try:
      report := call_ COMMAND-HELLO
      if report.data.size < 2: throw "the loader sent a short answer"
      return LoaderInfo --version=report.data[0] --selected-slot=report.data[1]
    finally:
      link_.attention false

  /** Erases the 32 KB of $slot in the program ($TARGET-PRG) or character flash. */
  erase --target/int --slot/int -> none:
    (SLOT-PRG-SIZE / SECTOR-SIZE).repeat: | sector |
      post_ COMMAND-ERASE --a=(slot-argument --target=target --slot=slot) --b=sector
    flush_

  /**
  Writes 32 KB to an erased slot and compares a checksum of the result.

  Calls $read-chunk with a start and an end address for every piece of the
    data, and $progress with the number of bytes done.
  */
  write --target/int --slot/int [read-chunk] [progress] -> none:
    a := slot-argument --target=target --slot=slot
    expected := 0xffff
    for from := 0; from < SLOT-PRG-SIZE; from += MAX-PAYLOAD:
      to := min from + MAX-PAYLOAD SLOT-PRG-SIZE
      chunk/ByteArray := read-chunk.call from to
      expected = crc16 chunk --seed=expected
      // Erased flash is all ones already.
      if not (chunk.every: it == 0xff):
        post_ COMMAND-WRITE --a=a --b=from >> 8 --c=from & 0xff chunk
      progress.call to
    flush_
    actual := checksum --target=target --slot=slot
    if actual != expected: throw "the flash does not hold what was written"

  /** The CRC-16 the loader computes over the 32 KB of a slot. */
  checksum --target/int --slot/int -> int:
    report := call_ COMMAND-SUM --a=(slot-argument --target=target --slot=slot)
    if report.data.size < 2: throw "the loader sent a short answer"
    return (report.data[0] << 8) | report.data[1]

  /** Reads bytes $from to $to of a slot back from the flash. */
  read --target/int --slot/int --from/int --to/int -> ByteArray:
    result := ByteArray to - from
    a := slot-argument --target=target --slot=slot
    for at := from; at < to; at += MAX-PAYLOAD:
      count := min MAX-PAYLOAD to - at
      report := call_ COMMAND-READ --a=a --b=at >> 8 --c=at & 0xff #[count]
      if report.data.size < count: throw "the loader sent a short answer"
      result.replace at - from report.data 0 count
    return result

  /**
  Writes the image to $slot, both flash chips.

  Calls $progress with a number from 0 to 100.
  */
  program image/Image --slot/int [progress] -> none:
    if not 1 <= slot <= 15: throw "slot $slot does not exist (1 to 15)"
    erase --target=TARGET-PRG --slot=slot
    progress.call 5
    erase --target=TARGET-CHR --slot=slot
    progress.call 10
    write --target=TARGET-PRG --slot=slot
        (: | from to | image.prg --from=from --to=to)
        (: | done | progress.call 10 + done * 45 / SLOT-PRG-SIZE)
    write --target=TARGET-CHR --slot=slot
        (: | from to | image.chr --from=from --to=to)
        (: | done | progress.call 55 + done * 45 / SLOT-CHR-SIZE)

  /**
  Reads the image in $slot back and returns the SHA-256 of the file it came
    from: $header, then $prg-size bytes of program and $chr-size bytes of
    character data.

  This is the proof of what the console runs, as far as the loader can be
    trusted.
  */
  hash --slot/int --header/ByteArray --prg-size/int --chr-size/int [progress] -> ByteArray:
    hasher := Sha256
    hasher.add header
    total := prg-size + chr-size
    done := 0
    [[TARGET-PRG, prg-size], [TARGET-CHR, chr-size]].do: | part/List |
      for from := 0; from < part[1]; from += SECTOR-SIZE:
        to := min from + SECTOR-SIZE part[1]
        hasher.add (read --target=part[0] --slot=slot --from=from --to=to)
        done += to - from
        progress.call done * 100 / total
    return hasher.get

  /**
  Makes $slot the one that starts when the console is switched on.

  The loader keeps the slot and its $control value in a sector of slot 0, so
    the console starts the game without waiting for the ESP32.
  */
  select slot/int --control/int -> none:
    call_ COMMAND-SELECT --a=slot --b=control

  /**
  Starts the game in $slot: the loader clears the console's memory, sets the
    control register of the mapper to $control and jumps to the game.

  The loader is gone afterwards, until the next $take-over.
  */
  start slot/int --control/int -> none:
    post_ COMMAND-START --a=slot --b=control
    pending_ = null

  // Sends a command. Its report comes with the next transaction.
  post_ command/int --a/int=0 --b/int=0 --c/int=0 payload/ByteArray=#[] -> Report:
    sequence_ = (sequence_ + 1) & 0xff
    bytes := encode-command command --sequence=sequence_ --a=a --b=b --c=c payload
    received/ByteArray? := null
    exception := catch --unwind=(: it != DEADLINE-EXCEEDED-ERROR):
      received = link_.exchange bytes --timeout=TIMEOUT
    if exception: throw NO-ANSWER
    report := Report.decode received
    if not report: throw NO-ANSWER
    if pending_:
      if report.sequence != pending_: throw "the loader lost a command"
      if report.status != STATUS-OK: throw (status-name report.status)
    pending_ = sequence_
    return report

  // Sends a command and fetches its report.
  call_ command/int --a/int=0 --b/int=0 --c/int=0 payload/ByteArray=#[] -> Report:
    post_ command --a=a --b=b --c=c payload
    return flush_

  // Fetches the report of the last command, if there is one.
  flush_ -> Report:
    return post_ COMMAND-NOP
