# Firmware

The [Toit](https://toitlang.org) program of the ESP32 on the cartridge.

| File | What |
|---|---|
| `src/main.toit` | start-up |
| `src/ble-service.toit` | Bluetooth service, [protocol](../docs/ble-protocol.md) |
| `src/manager.toit` | the requests: receive, commit, select, erase, verify |
| `src/ines.toit` | reads iNES files and lays them out for a slot |
| `src/cartridge.toit`, `protocol.toit`, `link.toit` | commands to the loader on the NES, [protocol](../docs/link-protocol.md) |
| `src/store.toit` | what the ESP32 keeps in its own flash |
| `src/bench.toit` | writes the first loader with the shift registers |
| `src/jtag.toit` | programs the mapper chip: plays an SVF file into its JTAG port |
| `src/pins.toit` | GPIO numbers |

## SDK

The program needs the Toit SDK with the pending Bluetooth and SPI target changes of
[close2/toit](https://github.com/close2/toit) (branch `pending/nebenuhr`), release
`v2.0.1-ble-host.5` or later. Stock Toit does not have `ble.v2` or `spi.Target`.

## Tests

```
toit pkg install          # once: the tests read a file through the host package
TOIT=/path/to/toit tests/run.sh
```

They run on a computer, against a model of the loader and the flash chips. The real loader is tested
in [../loader](../loader).

## Installing

Over the serial header J2 (3.3 V levels, 5 V supply), with an ESP32 firmware envelope of the SDK
release above:

```
toit compile --snapshot -o main.snapshot src/main.toit
toit tool firmware -e firmware-esp32.envelope container install main main.snapshot
toit tool firmware -e firmware-esp32.envelope flash --port /dev/ttyUSB0
```

Not run yet: there is no board.
