# Bluetooth protocol

The cartridge is a Bluetooth Low Energy peripheral named `NES-Tetris-XXXX` (the last two bytes of its
address). It has one service. Numbers of more than one byte have the low byte first.

Service `6e657300-7465-7472-6973-657370333200`

| Characteristic | UUID starts with | Access | Content |
|---|---|---|---|
| Status | `6e657301` | read, notify | see below |
| Command | `6e657302` | write | a command |
| Data | `6e657303` | write, write without response | offset (4 bytes), then file bytes |
| Slot | `6e657304` | read, notify | answer to DESCRIBE |

## Commands

| Byte 0 | Then | Does |
|---|---|---|
| 1 BEGIN | slot, size (4), SHA-256 (32), name (UTF-8) | announces a file |
| 2 COMMIT | | checks the file and writes it to its slot |
| 3 ABORT | | forgets the file |
| 4 SELECT | slot | starts the slot, now and at every power-on |
| 5 ERASE | slot | |
| 6 VERIFY | slot | reads the slot back and compares the SHA-256 |
| 7 RESTART | | starts the selected slot again, through the loader (which clears the console's memory) |
| 8 DESCRIBE | slot | puts the description into the Slot characteristic |

Slots are 1 to 14. The file is an iNES file (`.nes`): mapper 0 or 1, 16 or 32 KB of program, 8 to
32 KB of characters. Slot 0 takes the loader (`loader/build/loader.bin`, 65536 bytes, no header) and only works on the
bench. Slot 255 takes the program of the mapper chip (`hardware/cpld/mapper.svf`, about 100 KB); COMMIT
then programs the chip, which takes about half a minute and stops a running game.

COMMIT, SELECT, ERASE, VERIFY and RESTART stop the running game. They take up to a minute; watch the
Status characteristic.

## Sending a file

1. BEGIN.
2. Data writes in order, each with the offset of its first byte. Use writes with response, or watch
   "received" in Status when writing without.
3. COMMIT. The file is only written to the cartridge if its SHA-256 matches, so a broken transfer
   leaves the cartridge as it was.

## Status

| Byte | Meaning |
|---|---|
| 0 | protocol version, 1 |
| 1 | state: 0 idle, 1 receiving, 2 writing the cartridge, 3 verifying |
| 2 | progress, 0 to 100 |
| 3 | selected slot, 0 for none |
| 4 | last command |
| 5 | its result: 0 none, 1 running, 2 ok, 3 failed |
| 6 | number of commands started so far, wraps around after 255 |
| 7 to 10 | bytes of the file received |
| 11 ... | if failed: the reason as text |

The count tells whose result bytes 4 and 5 show: read it, send a command, and wait until it has grown
by one and the result is no longer "running". DESCRIBE does not count, and neither does a command that
arrives while four others wait: that one is dropped.

## Slot

`slot, 0` for an empty slot. Otherwise: slot, 1, MMC1 control value, program size in KB, character size
in KB, SHA-256 of the file (32 bytes), name.

There is no pairing and no PIN yet: anybody in range can change the cartridge. That has to change
before a tournament uses it.
