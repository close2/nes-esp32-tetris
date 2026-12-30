// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
The Bluetooth side: a GATT service an app uses to send images and to choose
  the slot that runs.

See docs/ble-protocol.md for the bytes.
*/

import ble.v2 as ble
import esp32
import io show LITTLE-ENDIAN
import log
import monitor

import .access
import .manager
import .store
import .visitors

SERVICE-UUID ::= "6e657300-7465-7472-6973-657370333200"
/** Read, notify: what the cartridge does right now, and how the last command ended. */
STATUS-UUID  ::= "6e657301-7465-7472-6973-657370333200"
/** Write: a command, see the `COMMAND-` constants. */
COMMAND-UUID ::= "6e657302-7465-7472-6973-657370333200"
/** Write: a piece of the file, a 4-byte offset (low byte first) and the bytes. */
DATA-UUID    ::= "6e657303-7465-7472-6973-657370333200"
/** Read, notify: the description of the slot last asked for. */
SLOT-UUID    ::= "6e657304-7465-7472-6973-657370333200"

/** Read: the challenge of this connection and the last command number, see $AccessSession. */
ACCESS-UUID  ::= "6e657305-7465-7472-6973-657370333200"

BLE-PROTOCOL-VERSION ::= 2

/** The answer to a command without a valid signature. */
ATT-NOT-SIGNED ::= 0x80

/** slot, size (4 bytes, low first), SHA-256 (32 bytes), name (UTF-8). */
BLE-BEGIN    ::= 1
BLE-COMMIT   ::= 2
BLE-ABORT    ::= 3
/** slot. */
BLE-SELECT   ::= 4
/** slot. */
BLE-ERASE    ::= 5
/** slot. */
BLE-VERIFY   ::= 6
BLE-RESTART  ::= 7
/** slot. The answer appears in the slot characteristic. */
BLE-DESCRIBE ::= 8
/** Does nothing. With it an app finds out whether it has the right code. */
BLE-CHECK    ::= 9

RESULT-NONE    ::= 0
RESULT-RUNNING ::= 1
RESULT-OK      ::= 2
RESULT-FAILED  ::= 3

/** Turns the bytes of a command into a call of the manager. */
class Commands:
  manager_/Manager

  constructor .manager_:

  /** Runs the command in $bytes. Throws a string if it fails. */
  run bytes/ByteArray -> none:
    if bytes.is-empty: throw "empty command"
    op := bytes[0]
    if op == BLE-BEGIN:
      if bytes.size < 38: throw "short command"
      manager_.begin-upload
          --slot=bytes[1]
          --size=LITTLE-ENDIAN.uint32 bytes 2
          --sha256=bytes[6..38].copy
          --name=bytes[38..].to-string-non-throwing
    else if op == BLE-COMMIT: manager_.commit
    else if op == BLE-ABORT: manager_.abort
    else if op == BLE-RESTART: manager_.restart
    else if op == BLE-SELECT or op == BLE-ERASE or op == BLE-VERIFY:
      if bytes.size < 2: throw "short command"
      if op == BLE-SELECT: manager_.select bytes[1]
      else if op == BLE-ERASE: manager_.erase bytes[1]
      else: manager_.verify bytes[1]
    else:
      throw "unknown command $op"

  /** A piece of the file. */
  data bytes/ByteArray -> none:
    if bytes.size < 5: throw "short data"
    manager_.receive --offset=(LITTLE-ENDIAN.uint32 bytes 0) bytes[4..]

  /**
  The status bytes: protocol version, state, progress, selected slot (0 for
    none), last command, its result, the number of commands started so far
    (one byte, wraps around), received bytes (4, low first), and the error
    text of a failed command.

  The count tells an app that the result it sees belongs to the command it
    sent, and not to an equal one before it.
  */
  status --last-op/int --result/int --count/int -> ByteArray:
    head := ByteArray 11
    head[0] = BLE-PROTOCOL-VERSION
    head[1] = manager_.state
    head[2] = manager_.progress
    head[3] = manager_.directory.selected or 0
    head[4] = last-op
    head[5] = result
    head[6] = count & 0xff
    LITTLE-ENDIAN.put-uint32 head 7 manager_.received
    text := result == RESULT-FAILED and manager_.last-error ? manager_.last-error : ""
    return head + text.to-byte-array

  /**
  The description of $slot: slot, 1 if it holds an image, control value,
    program and character size in KB, SHA-256 of the file, name.
  */
  describe slot/int -> ByteArray:
    info/SlotInfo? := 1 <= slot <= Directory.SLOTS ? manager_.directory[slot] : null
    if not info: return #[slot, 0]
    return #[slot, 1, info.control, info.prg-size / 1024, info.chr-size / 1024] + info.sha256 + info.name.to-byte-array

/**
The GATT server.

Short requests are answered at once. Commands that take long (a commit
  writes the flash for about a minute) run in a task of their own, and the
  status characteristic tells how far they are.
*/
class BleService:
  commands_/Commands
  records_/Records
  code_/AccessCode? := null
  sessions_/List ::= []  // Of Session_.
  visitors_/Visitors ::= Visitors
  // The connection that sent the last BEGIN; only it may send data.
  uploader_/ble.Connection? := null
  manager_/Manager
  jobs_/monitor.Channel ::= monitor.Channel 4
  changed_/monitor.Semaphore ::= monitor.Semaphore
  last-op_/int := 0
  result_/int := RESULT-NONE
  count_/int := 0
  status_/ble.Characteristic? := null
  slot_/ble.Characteristic? := null

  /** The access code of the cartridge is kept in $records. */
  constructor .manager_ --records/Records:
    records_ = records
    commands_ = Commands manager_

  /** The advertised name: unique per cartridge, from the address of the ESP32. */
  static name -> string:
    mac := esp32.mac-address
    return "NES-Tetris-$(%02X mac[4])$(%02X mac[5])"

  /** Serves centrals. Does not return. */
  run -> none:
    adapter := ble.Adapter
    server := ble.GattServer
    service := server.add-service (ble.BleUuid SERVICE-UUID)
    status_ = service.add-characteristic (ble.BleUuid STATUS-UUID)
        --read
        --notify
        --value=status-bytes_
        --on-read=(:: | _ | status-bytes_)
    service.add-characteristic (ble.BleUuid COMMAND-UUID)
        --write
        --validate=(:: | connection/ble.Connection value/ByteArray | check-command_ connection value)
        --on-write=(:: | connection/ble.Connection value/ByteArray | on-command_ connection value)
    service.add-characteristic (ble.BleUuid DATA-UUID)
        --write
        --write-without-response
        --on-write=(:: | connection/ble.Connection value/ByteArray | on-data_ connection value)
    slot_ = service.add-characteristic (ble.BleUuid SLOT-UUID)
        --read
        --notify
        --value=#[0, 0]
    service.add-characteristic (ble.BleUuid ACCESS-UUID)
        --read
        --on-read=(:: | connection/ble.Connection _ | (session_ connection).to-byte-array)
    name := BleService.name
    peripheral := adapter.peripheral server
        --advertisement=(ble.Advertisement [
            ble.DataBlock.flags --general-discovery,
            ble.DataBlock.name name,
          ])
        --name=name
        --max-connections=Visitors.PLACES
    // Not earlier: the random numbers need Bluetooth to be on.
    code_ = AccessCode.load records_
    // The serial header is inside the cartridge, so who can read this can
    // also read the label.
    print "access code of $name: $code_"
    manager_.on-change = :: changed_.up
    task --background:: work_
    task --background:: notify_
    task --background:: keep-place-free_
    log.info "bluetooth: advertising as $name"
    while true:
      connection/ble.Connection? := null
      error := catch --trace: connection = peripheral.accept
      if error:
        sleep --ms=1000
        continue
      log.info "bluetooth: $connection.peer connected"
      visitors_.add connection --now=now_
      task --background::
        connection.wait-closed
        sessions_.filter --in-place: it.connection != connection
        visitors_.remove connection
        if uploader_ == connection: uploader_ = null
        connection.close

  static now_ -> Duration:
    return Duration --us=Time.monotonic-us

  // Disconnects strangers who would keep everybody else out.
  keep-place-free_ -> none:
    while true:
      sleep --ms=1000
      connection/ble.Connection? := visitors_.who-leaves --now=now_
      if connection:
        log.info "bluetooth: $connection.peer has to leave"
        // The task that waits for the end of the connection does the rest.
        catch --trace: connection.disconnect

  status-bytes_ -> ByteArray:
    return commands_.status --last-op=last-op_ --result=result_ --count=count_

  session_ connection/ble.Connection -> AccessSession:
    sessions_.do: | session/Session_ | if session.connection == connection: return session.access
    session := Session_ connection (AccessSession code_)
    sessions_.add session
    return session.access

  /** Anybody may look at the slots; everything else needs the code. */
  static is-open_ bytes/ByteArray -> bool:
    return bytes.size == 2 and bytes[0] == BLE-DESCRIBE

  // Refuses a command before it is taken, so that the app learns about it.
  check-command_ connection/ble.Connection bytes/ByteArray -> none:
    if is-open_ bytes: return
    if not (session_ connection).is-valid bytes: throw (ble.AttError ATT-NOT-SIGNED)

  on-command_ connection/ble.Connection frame/ByteArray -> none:
    if is-open_ frame:
      description := commands_.describe frame[1]
      slot_.value = description
      catch: slot_.notify description
      return
    bytes := (session_ connection).open frame
    if not bytes: return
    visitors_.trust connection
    if bytes[0] == BLE-CHECK: return
    // Commands wait while another one runs, but not many of them.
    if not jobs_.try-send bytes:
      log.warn "bluetooth: busy, command dropped"
      return
    if bytes[0] == BLE-BEGIN: uploader_ = connection

  on-data_ connection/ble.Connection bytes/ByteArray -> none:
    // The data is not signed: BEGIN is, and it has the SHA-256 of the file.
    if connection != uploader_: return
    exception := catch --unwind=(: it is not string): commands_.data bytes
    // The status shows the command that runs, if there is one. Then the app
    // sees from the number of received bytes that something went wrong.
    if exception and result_ != RESULT-RUNNING:
      last-op_ = BLE-BEGIN
      result_ = RESULT-FAILED
      changed_.up

  work_ -> none:
    while true:
      bytes/ByteArray := jobs_.receive
      last-op_ = bytes.is-empty ? 0 : bytes[0]
      result_ = RESULT-RUNNING
      count_++
      changed_.up
      exception := catch --trace=(: it is not string): commands_.run bytes
      if exception: log.warn "bluetooth: command $last-op_ failed: $exception"
      result_ = exception ? RESULT-FAILED : RESULT-OK
      changed_.up

  notify_ -> none:
    while true:
      changed_.down
      // Many changes in a row need one notification.
      while changed_.count > 0: changed_.down
      bytes := status-bytes_
      status_.value = bytes
      catch: status_.notify bytes
      sleep --ms=50

/** A connection and what it has proved. */
class Session_:
  connection/ble.Connection
  access/AccessSession
  constructor .connection .access:
