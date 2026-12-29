// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import gpio
import spi

import .protocol

/** The wires between the ESP32 and the loader on the NES. */
interface Link:
  /**
  Raises or lowers the request to take over the console.

  While the request is raised, the mapper shows slot 0 to the console, so
    the running game ends and the loader starts.
  */
  attention value/bool -> none

  /**
  Runs one transaction: offers $command to the loader and returns the bytes
    the loader sent meanwhile.

  Throws `DEADLINE_EXCEEDED` if the loader does not fetch the command in
    time, for example because the console is off.
  */
  exchange command/ByteArray --timeout/Duration -> ByteArray

  close -> none

/**
The link on the cartridge: the ESP32 is an SPI target, the NES program
  clocks the bits through the mapper.

Two more lines frame the transactions. The ESP32 raises `ready` when a
  command waits, and the loader reads that line before it starts to clock.
  `attention` is the take-over request.
*/
class SpiLink implements Link:
  target_/spi.Target
  ready_/gpio.Pin
  attention_/gpio.Pin

  /**
  $from-nes is the data line the NES drives, $to-nes the one the ESP32 drives.
  */
  constructor --clock/int --from-nes/int --to-nes/int --cs/int --ready/int --attention/int:
    ready_ = gpio.Pin ready --output --value=0
    attention_ = gpio.Pin attention --output --value=0
    // No DMA: on the ESP32 a target with DMA cannot send and receive in the
    // same transaction. Without it a transaction is at most 64 bytes.
    target_ = spi.Target
        --mosi=from-nes
        --miso=to-nes
        --clock=clock
        --cs=cs
        --max-transfer-size=MAX-TRANSACTION
        --dma=false

  attention value/bool -> none:
    attention_.set (value ? 1 : 0)

  exchange command/ByteArray --timeout/Duration -> ByteArray:
    try:
      with-timeout timeout:
        return target_.transfer command
            --receive-size=MAX-TRANSACTION
            --fill-byte=0
            --when-armed=: ready_.set 1
    finally:
      ready_.set 0
    unreachable

  close -> none:
    target_.close
    ready_.close
    attention_.close
