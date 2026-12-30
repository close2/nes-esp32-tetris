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
  /** The loader arrives within 0.2 s of a take-over. */
  static TAKE-OVER-TIMEOUT ::= Duration --s=1
  static TAKE-OVER-ATTEMPTS ::= 3
  /** The flash slots the loader occupies itself. */
  static LOADER-SLOTS ::= 2
  /** The number of slots for images. */
  static SLOTS ::= 14
  /** The loader needs about 1.5 s for the checksum of one chip. */
  static SUM-TIMEOUT ::= Duration --s=10
  static NO-ANSWER ::= "the loader does not answer. Switch the console on, or press its Reset button, and try again"
  /** The loader needs less than 0.1 s to start a game. */
  static START-TIMEOUT-MS ::= 500
  static START-ATTEMPTS ::= 3
  static NOT-STARTED ::= "the loader did not start the game"

  link_/Link
  sequence_/int := 0
  /** The sequence number of the command whose report has not come yet. */
  pending_/int? := null

  constructor .link_:

  /**
  Ends the running game and waits for the loader.

  A take-over can fail if it hits the game in the 20 bytes where slot 0 has
    code (see loader/loader.s). The next request then finds the CPU elsewhere,
    so this method tries up to $TAKE-OVER-ATTEMPTS times.

  Throws $NO-ANSWER if the loader does not come.
  */
  take-over -> LoaderInfo:
    TAKE-OVER-ATTEMPTS.repeat: | attempt |
      pending_ = null
      link_.attention true
      try:
        last := attempt == TAKE-OVER-ATTEMPTS - 1
        exception := catch --unwind=(: last or it is not string):
          post_ COMMAND-HELLO --timeout=TAKE-OVER-TIMEOUT
          report := flush_
          if report.data.size < 2: throw "the loader sent a short answer"
          return LoaderInfo --version=report.data[0] --selected-slot=(user-slot_ report.data[1])
      finally:
        link_.attention false
      sleep --ms=50
    unreachable

  /** Erases the 32 KB of $slot in the program ($TARGET-PRG) or character flash. */
  erase --target/int --slot/int -> none:
    (SLOT-PRG-SIZE / SECTOR-SIZE).repeat: | sector |
      post_ COMMAND-ERASE --a=(slot-argument --target=target --slot=(flash-slot_ slot)) --b=sector
    flush_

  /**
  Writes 32 KB to an erased slot and compares a checksum of the result.

  Calls $read-chunk with a start and an end address for every piece of the
    data, and $progress with the number of bytes done.
  */
  write --target/int --slot/int [read-chunk] [progress] -> none:
    a := slot-argument --target=target --slot=(flash-slot_ slot)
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
    post_ COMMAND-SUM --a=(slot-argument --target=target --slot=(flash-slot_ slot))
    // The loader takes the next command only when it is done with this one.
    report := post_ COMMAND-NOP --timeout=SUM-TIMEOUT
    if report.data.size < 2: throw "the loader sent a short answer"
    return (report.data[0] << 8) | report.data[1]

  /** Reads bytes $from to $to of a slot back from the flash. */
  read --target/int --slot/int --from/int --to/int -> ByteArray:
    result := ByteArray to - from
    a := slot-argument --target=target --slot=(flash-slot_ slot)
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
    if not 1 <= slot <= SLOTS: throw "slot $slot does not exist (1 to $SLOTS)"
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
  Slot 0 means none: the loader then waits for commands.

  The loader keeps the slot and its $control value in a sector of slot 0, so
    the console starts the game without waiting for the ESP32.
  */
  select slot/int --control/int -> none:
    call_ COMMAND-SELECT --a=(flash-slot_ slot) --b=control

  /**
  Starts the game in $slot: the loader clears the console's memory, sets the
    control register of the mapper to $control and jumps to the game.

  The loader is gone afterwards, until the next $take-over. So it cannot
    report that a command arrived damaged; the mapper shows whether the game
    runs, and if it does not the command is sent again.

  Throws $NOT-STARTED if the loader keeps the console.
  */
  start slot/int --control/int -> none:
    START-ATTEMPTS.repeat:
      post_ COMMAND-START --a=(flash-slot_ slot) --b=control
      pending_ = null
      (START-TIMEOUT-MS / 10).repeat:
        if link_.game-runs: return
        sleep --ms=10
    throw NOT-STARTED

  // Slots 1 to 14 of the images are slots 2 to 15 of the flash. 0 is "none".
  static flash-slot_ slot/int -> int:
    return slot == 0 ? 0 : slot + LOADER-SLOTS - 1

  static user-slot_ slot/int -> int:
    return slot < LOADER-SLOTS ? 0 : slot - LOADER-SLOTS + 1

  // Sends a command. Its report comes with the next transaction.
  post_ command/int --a/int=0 --b/int=0 --c/int=0 --timeout/Duration=TIMEOUT payload/ByteArray=#[] -> Report:
    sequence_ = (sequence_ + 1) & 0xff
    bytes := encode-command command --sequence=sequence_ --a=a --b=b --c=c payload
    received/ByteArray? := null
    exception := catch --unwind=(: it != DEADLINE-EXCEEDED-ERROR):
      received = link_.exchange bytes --timeout=timeout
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
