// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
The program of the ESP32 on the cartridge.

It receives images over Bluetooth, keeps them in its own flash until they
  are complete and checked, and then has the loader on the NES write them to
  the cartridge.
*/

import gpio
import log

import .bench
import .ble-service
import .cartridge
import .jtag
import .link
import .manager
import .pins
import .store

main:
  led := gpio.Pin LED --output --value=1
  game := gpio.Pin CPLD-AUX --input
  link := SpiLink
      --clock=LINK-SCK
      --from-nes=LINK-MOSI
      --to-nes=LINK-MISO
      --cs=LINK-CS
      --ready=LINK-READY
      --attention=LINK-ATTN
      --game=game
  bench := BenchBus
      --data=SR-DATA
      --clock=SR-CLK
      --latch=SR-LATCH
      --enable=PROG-EN
      --m2-sense=M2-SENSE
      --game=game
  records := FlashRecords
  manager := Manager
      --cartridge=Cartridge link
      --staging=FlashStaging
      --directory=Directory records
      --loader-writer=BenchWriter bench
      --logic-writer=JtagLogicWriter
          GpioJtag --tck=CPLD-TCK --tms=CPLD-TMS --tdi=CPLD-TDI --tdo=CPLD-TDO
  log.info "nes-esp32-tetris: selected slot $manager.directory.selected, console $(bench.console-runs ? "on" : "off")"
  led.set 0
  (BleService manager --records=records).run
