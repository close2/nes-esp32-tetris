# Link between the ESP32 and the loader

The loader on the NES is the SPI controller (mode 0, most significant bit first). It clocks every bit
through the mapper registers at `$6000-$7FFF` (see [design.md](design.md)). The ESP32 is the target.

## A transaction

1. The ESP32 has a command, arms its SPI target and raises READY. For a take-over it raises ATTN
   only now, so that the loader finds the command when it arrives.
2. The loader sees READY, lowers /CS and clocks up to 64 bytes: it sends its report and receives the
   command.
3. The loader raises /CS, waits until the ESP32 has lowered READY, and executes the command.

The loader clocks only as many bytes as the command and the report have.

The report in a transaction belongs to the command of the transaction **before**. To get the result of
a command, the ESP32 sends a NOP after it. Commands without a result worth waiting for (WRITE) are sent
one after the other; a failed one shows up in the next report and stops the sequence.

64 bytes is the limit of the ESP32's SPI target without DMA, and with DMA it cannot send and receive in
one transaction.

## Command, ESP32 to NES

| Byte | Meaning |
|---|---|
| 0 | command |
| 1 | sequence number |
| 2 | a |
| 3 | b |
| 4 | c |
| 5 | n: number of data bytes, at most 56 |
| 6 ... | data |
| 6 + n | CRC-8 (polynomial 0x07, start 0xFF) over bytes 0 to 5 + n |

| Command | a | b | c | Data | Report data |
|---|---|---|---|---|---|
| 0 NOP | | | | | |
| 1 HELLO | | | | | loader version, selected slot |
| 2 ERASE | chip << 7 \| slot | sector 0 to 7 | | | |
| 3 WRITE | chip << 7 \| slot | address high | address low | bytes | |
| 4 READ | chip << 7 \| slot | address high | address low | count | bytes |
| 5 SUM | chip << 7 \| slot | | | | CRC-16 of the 32 KB, high byte first |
| 6 SELECT | slot | MMC1 control | | | |
| 7 START | slot | MMC1 control | | | none, see below |

Chip 0 is the PRG flash, chip 1 the CHR flash. Slots are flash slots: 2 to 15 hold the images, and
SELECT with slot 0 means that no image is selected. The CRC-16 is CRC-16/CCITT-FALSE (polynomial 0x1021,
start 0xFFFF). ERASE and WRITE to slots 0 and 1, the loader's own, are refused.

## Report, NES to ESP32

| Byte | Meaning |
|---|---|
| 0 | 0xA5 |
| 1 | sequence number of the command it is about |
| 2 | status: 0 ok, 1 damaged command, 2 flash did not take the data, 3 unknown command, 4 refused |
| 3 | flags, 0 for now |
| 4 ... | data; its length follows from the command |

The report has no checksum of its own. What matters is checked end to end: written data by SUM, read
data by the SHA-256 of the whole file.

A console that is off sends no clock, so the ESP32's transaction times out: after 1 s for the first
command of a take-over (which is then tried again, three times in all), 3 s otherwise, 10 s for SUM.

START has no answer, since the loader is gone. The ESP32 looks at the line that is high while a game runs
instead; if it stays low for 0.5 s, it sends START again, three times in all.

A command of zeros has a wrong CRC. That is what the loader reads when no ESP32 drives the lines.

The ESP32 side is `firmware/src/protocol.toit` and `cartridge.toit`; `firmware/tests/fake-loader.toit`
is a model of the loader side. The loader itself is `loader/loader.s`, and `loader/sim/driver.py`
is the ESP32 side again, in Python, for the loader's tests.
