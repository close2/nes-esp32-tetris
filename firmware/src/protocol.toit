// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
The messages between the ESP32 and the loader, the small NES program in slot 0.

The NES is the SPI controller: its program clocks every bit. The ESP32 is the
  target. One transaction carries a command to the NES and, at the same time,
  a report from the NES about the command of the transaction before.

See docs/link-protocol.md.
*/

/** The most bytes in one transaction: the limit of the ESP32 without DMA. */
MAX-TRANSACTION ::= 64
COMMAND-HEADER-SIZE ::= 6
/** The most data bytes in one command or report. */
MAX-PAYLOAD ::= 56
REPORT-HEADER-SIZE ::= 4
REPORT-MAGIC ::= 0xa5

COMMAND-NOP    ::= 0x00
COMMAND-HELLO  ::= 0x01
COMMAND-ERASE  ::= 0x02
COMMAND-WRITE  ::= 0x03
COMMAND-READ   ::= 0x04
COMMAND-SUM    ::= 0x05
COMMAND-SELECT ::= 0x06
COMMAND-START  ::= 0x07

TARGET-PRG ::= 0
TARGET-CHR ::= 1

STATUS-OK       ::= 0
STATUS-BAD-CRC  ::= 1
STATUS-FLASH    ::= 2
STATUS-UNKNOWN  ::= 3
STATUS-REFUSED  ::= 4

/** The size of the sectors the flash erases. */
SECTOR-SIZE ::= 4096

status-name status/int -> string:
  if status == STATUS-OK: return "ok"
  if status == STATUS-BAD-CRC: return "the loader received a damaged command"
  if status == STATUS-FLASH: return "the flash did not take the data"
  if status == STATUS-UNKNOWN: return "the loader does not know the command"
  if status == STATUS-REFUSED: return "the loader refused the command"
  return "status $status"

/**
CRC-8 with the polynomial 0x07, most significant bit first, start value 0xff.

Chosen because eight shifts per byte are cheap on the 6502. The start value
  makes a frame of zeros invalid: that is what the loader receives from an
  ESP32 that is not there.
*/
crc8 bytes/ByteArray --from/int=0 --to/int=bytes.size -> int:
  crc := 0xff
  for i := from; i < to; i++:
    crc ^= bytes[i]
    8.repeat:
      crc = (crc & 0x80 != 0) ? ((crc << 1) ^ 0x07) & 0xff : (crc << 1) & 0xff
  return crc

/** CRC-16/CCITT-FALSE, the checksum of the $COMMAND-SUM command. */
crc16 bytes/ByteArray --from/int=0 --to/int=bytes.size --seed/int=0xffff -> int:
  crc := seed
  for i := from; i < to; i++:
    crc ^= bytes[i] << 8
    8.repeat:
      crc = (crc & 0x8000 != 0) ? ((crc << 1) ^ 0x1021) & 0xffff : (crc << 1) & 0xffff
  return crc

/**
Builds the bytes of a command.

Byte 0 is the command, 1 the sequence number, 2 to 4 the arguments, 5 the
  number of data bytes. The data follows, then a CRC-8 of everything before it.
*/
encode-command command/int --sequence/int --a/int=0 --b/int=0 --c/int=0 payload/ByteArray=#[] -> ByteArray:
  if payload.size > MAX-PAYLOAD: throw "OUT_OF_RANGE"
  bytes := ByteArray COMMAND-HEADER-SIZE + payload.size + 1
  bytes[0] = command
  bytes[1] = sequence & 0xff
  bytes[2] = a & 0xff
  bytes[3] = b & 0xff
  bytes[4] = c & 0xff
  bytes[5] = payload.size
  bytes.replace COMMAND-HEADER-SIZE payload
  bytes[bytes.size - 1] = crc8 bytes --to=bytes.size - 1
  return bytes

/** The first argument of the commands that address a slot. */
slot-argument --target/int --slot/int -> int:
  if not 0 <= slot <= 15: throw "OUT_OF_RANGE"
  return (target << 7) | slot

/** What the loader says about the command before the current one. */
class Report:
  /** The sequence number of the command the report is about. */
  sequence/int
  status/int
  /** Whether the loader runs from the console's memory and can write flash. */
  flags/int
  data/ByteArray

  constructor --.sequence --.status --.flags --.data:

  /**
  Decodes the bytes the loader sent during a transaction.

  Returns null if they do not come from a running loader, for example
    because the console is off and the line reads all ones or zeros.
  */
  static decode bytes/ByteArray -> Report?:
    if bytes.size < REPORT-HEADER-SIZE or bytes[0] != REPORT-MAGIC: return null
    return Report
        --sequence=bytes[1]
        --status=bytes[2]
        --flags=bytes[3]
        --data=bytes[REPORT-HEADER-SIZE..]

/** Builds the bytes of a report. Used by the simulated loader of the tests. */
encode-report --sequence/int --status/int --flags/int=0 data/ByteArray=#[] -> ByteArray:
  bytes := ByteArray REPORT-HEADER-SIZE + data.size
  bytes[0] = REPORT-MAGIC
  bytes[1] = sequence
  bytes[2] = status
  bytes[3] = flags
  bytes.replace REPORT-HEADER-SIZE data
  return bytes
