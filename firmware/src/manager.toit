// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import crypto.sha256 show Sha256
import monitor

import .cartridge
import .ines
import .store

/** Writes the loader to slot 0 of a cartridge that is not in a console. */
interface LoaderWriter:
  /** Calls $progress with a number from 0 to 100. */
  write-loader source/Source [progress] -> none

/** Programs the mapper chip (the CPLD). */
interface LogicWriter:
  /** $source holds an SVF file. Calls $progress with a number from 0 to 100. */
  write-logic source/Source [progress] -> none

/** The slot number that stands for the mapper chip in an upload. */
LOGIC-SLOT ::= 255

/** The size of a loader file: the program of flash slots 0 and 1, 32 KB each. */
LOADER-SIZE ::= 64 * 1024

STATE-IDLE        ::= 0
STATE-RECEIVING   ::= 1
STATE-PROGRAMMING ::= 2
STATE-VERIFYING   ::= 3

/**
Everything a person can ask of the cartridge: receive a file, write it to a
  slot, choose the slot that runs, and prove what a slot holds.

One request runs at a time. A request that fails throws a string that says
  why; the same string stays in $last-error.

A file can arrive while other requests run. Only $commit, $abort, a new
  $begin-upload and a wrong piece of data end its reception.

The descriptions in $directory are what the ESP32 believes about the
  cartridge. They change only while the loader answers, just before the flash
  does, so that they stay true if the console is off.
*/
class Manager:
  cartridge_/Cartridge
  staging_/Staging
  directory/Directory
  mutex_/monitor.Mutex ::= monitor.Mutex

  state/int := STATE-IDLE
  /** How far the current request is, 0 to 100. */
  progress/int := 0
  last-error/string? := null
  /** Called without arguments whenever $state or $progress change. */
  on-change/Lambda? := null

  // The file that is being received.
  receiving_/bool := false
  upload-slot_/int := 0
  upload-name_/string := ""
  upload-sha256_/ByteArray := #[]
  received_/int := 0

  loader-writer_/LoaderWriter?
  logic-writer_/LogicWriter?

  constructor --cartridge/Cartridge --staging/Staging --.directory
      --loader-writer/LoaderWriter?=null
      --logic-writer/LogicWriter?=null:
    cartridge_ = cartridge
    staging_ = staging
    loader-writer_ = loader-writer
    logic-writer_ = logic-writer

  /** The number of bytes of the current file that have arrived. */
  received -> int: return received_

  /**
  Prepares for a file of $size bytes for $slot.

  $sha256 is the hash the sender computed; $commit compares it.

  Slot 0 takes the loader instead of a game: a file of $LOADER-SIZE bytes
    without a header (loader/build/loader.bin). That only works on the bench, see $LoaderWriter.

  Slot $LOGIC-SLOT takes the program of the mapper chip, an SVF file
    (hardware/cpld/mapper.svf), see $LogicWriter.
  */
  begin-upload --slot/int --size/int --sha256/ByteArray --name/string -> none:
    run_:
      // Whoever starts a new upload gives up the old one, even if this one is refused.
      receiving_ = false
      if slot == 0:
        if not loader-writer_: throw "this cartridge cannot write its loader"
        if size != LOADER-SIZE: throw "a loader has $LOADER-SIZE bytes, not $size"
      else if slot == LOGIC-SLOT:
        if not logic-writer_: throw "this cartridge cannot program its mapper chip"
        if not 0 < size <= staging_.capacity: throw "a file of $size bytes is too large"
      else:
        check-slot_ slot
        if not HEADER-SIZE < size <= MAX-FILE-SIZE:
          throw "a file of $size bytes does not fit a slot"
      if sha256.size != 32: throw "the SHA-256 must have 32 bytes"
      staging_.reset size
      upload-slot_ = slot
      upload-name_ = name
      upload-sha256_ = sha256
      received_ = 0
      receiving_ = true

  /**
  Takes the next piece of the file. Pieces must come in order.

  Does not wait for a request that runs, since it does not need the cartridge.
  */
  receive --offset/int data/ByteArray -> none:
    exception := catch --unwind=(: it is not string):
      if not receiving_: throw "no upload was started"
      if offset != received_: throw "expected the bytes from $received_, got $offset"
      if offset + data.size > staging_.size: throw "more bytes than announced"
      staging_.write --at=offset data
      received_ += data.size
    if exception:
      receiving_ = false
      last-error = exception
    // A request that runs shows its own state.
    if state == STATE-IDLE or state == STATE-RECEIVING: rest_
    if exception: throw exception

  /**
  Checks the received file and writes it to its slot.

  The game that was running is stopped for this. Afterwards the selected
    slot starts again.
  */
  commit -> none:
    run_:
      if not receiving_: throw "no upload was started"
      receiving_ = false
      if received_ != staging_.size: throw "only $received_ of $staging_.size bytes arrived"
      hasher := Sha256
      for from := 0; from < staging_.size; from += 4096:
        hasher.add (staging_.read --from=from --to=(min from + 4096 staging_.size))
      if hasher.get != upload-sha256_: throw "the file was damaged on the way (SHA-256 differs)"
      slot := upload-slot_
      if slot == 0:
        set-state_ STATE-PROGRAMMING 0
        loader-writer_.write-loader staging_: set-state_ STATE-PROGRAMMING it
        return
      if slot == LOGIC-SLOT:
        set-state_ STATE-PROGRAMMING 0
        logic-writer_.write-logic staging_: set-state_ STATE-PROGRAMMING it
        return
      image := Image staging_
      set-state_ STATE-PROGRAMMING 0
      with-loader_:
        forget_ slot
        cartridge_.program image --slot=slot: set-state_ STATE-PROGRAMMING it
        directory[slot] = SlotInfo
            --name=upload-name_
            --sha256=upload-sha256_
            --header=image.header
            --prg-size=image.prg-size
            --chr-size=image.chr-size
            --control=image.control
        if not directory.selected: select-in-loader_ slot

  /** Forgets the file that is being received. */
  abort -> none:
    run_: receiving_ = false

  /** Makes $slot the one that runs, now and whenever the console is switched on. */
  select slot/int -> none:
    run_:
      check-slot_ slot
      if not directory[slot]: throw "slot $slot is empty"
      with-loader_: select-in-loader_ slot

  /** Erases $slot. */
  erase slot/int -> none:
    run_:
      check-slot_ slot
      set-state_ STATE-PROGRAMMING 0
      with-loader_:
        forget_ slot
        cartridge_.erase --target=0 --slot=slot
        set-state_ STATE-PROGRAMMING 50
        cartridge_.erase --target=1 --slot=slot

  /**
  Reads $slot back from the cartridge and compares it with the hash of the
    file it was written from.

  Returns the SHA-256 of what the cartridge holds.
  */
  verify slot/int -> ByteArray:
    result/ByteArray? := null
    run_:
      check-slot_ slot
      info := directory[slot]
      if not info: throw "slot $slot is empty"
      set-state_ STATE-VERIFYING 0
      with-loader_:
        result = cartridge_.hash --slot=slot
            --header=info.header
            --prg-size=info.prg-size
            --chr-size=info.chr-size
            : set-state_ STATE-VERIFYING it
      if result != info.sha256: throw "slot $slot does not hold the file it was written from"
    return result

  /** Stops the game and starts the selected slot again, like the Reset button. */
  restart -> none:
    run_: with-loader_: null

  check-slot_ slot/int -> none:
    if not 1 <= slot <= Directory.SLOTS: throw "slot $slot does not exist (1 to $Directory.SLOTS)"

  select-in-loader_ slot/int -> none:
    cartridge_.select slot --control=directory[slot].control
    directory.selected = slot

  // The flash of $slot is about to change: its description is wrong from now
  // on, and the console must not start it half-written when it is switched on.
  forget_ slot/int -> none:
    if directory.selected == slot: cartridge_.select 0 --control=0
    directory.remove slot

  // Runs the block while the loader has the console, then starts the game.
  with-loader_ [block] -> none:
    loader := cartridge_.take-over
    try:
      // The loader has its own record of the selected slot, for starting the
      // console. The two differ if an answer got lost, or if the ESP32 got a
      // new flash. Then the one people can see on their phones counts.
      wanted := directory.selected or 0
      if loader.selected-slot != wanted:
        cartridge_.select wanted --control=(wanted == 0 ? 0 : directory[wanted].control)
      block.call
    finally: | is-exception _ |
      slot := directory.selected
      info := slot ? directory[slot] : null
      // Without a game to start, the loader keeps the console and shows that.
      if info:
        if is-exception: catch: cartridge_.start slot --control=info.control
        else: cartridge_.start slot --control=info.control

  run_ [block] -> none:
    mutex_.do:
      last-error = null
      try:
        exception := catch --unwind=(: it is not string): block.call
        if exception:
          last-error = exception
          throw exception
      finally:
        rest_

  // The state while no request runs.
  rest_ -> none:
    if receiving_: set-state_ STATE-RECEIVING received_ * 100 / staging_.size
    else: set-state_ STATE-IDLE 0

  set-state_ new-state/int new-progress/int -> none:
    if new-state == state and new-progress == progress: return
    state = new-state
    progress = new-progress
    if on-change: on-change.call
