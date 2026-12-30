# Bluetooth protocol

The cartridge is a Bluetooth Low Energy peripheral named `NES-Tetris-XXXX` (the last two bytes of its
address). It has one service. Numbers of more than one byte have the low byte first.

Service `6e657300-7465-7472-6973-657370333200`

| Characteristic | UUID starts with | Access | Content |
|---|---|---|---|
| Status | `6e657301` | read, notify | see below |
| Command | `6e657302` | write | a command, signed (see "The code") |
| Data | `6e657303` | write, write without response | offset (4 bytes), then file bytes |
| Slot | `6e657304` | read, notify | answer to DESCRIBE |
| Access | `6e657305` | read | challenge (16), number of the last command (4), both of this connection |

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
| 8 DESCRIBE | slot | puts the description into the Slot characteristic; needs no signature |
| 9 CHECK | | nothing; for trying a code |

Slots are 1 to 14. The file is an iNES file (`.nes`): mapper 0 or 1, 16 or 32 KB of program, 8 to
32 KB of characters, and nothing after them. NES 2.0 headers are understood. Slot 0 takes the loader (`loader/build/loader.bin`, 65536 bytes, no header) and only works on the
bench. Slot 255 takes the program of the mapper chip (`hardware/cpld/mapper.svf`, about 100 KB); COMMIT
then programs the chip, which takes about half a minute and stops a running game.

COMMIT, SELECT, ERASE, VERIFY and RESTART stop the running game. They take up to a minute; watch the
Status characteristic.

## Connections

The cartridge serves two phones at once. Anybody can connect, so there is a rule against strangers who
keep both places: while both are taken, the cartridge disconnects whoever has been connected for a
minute without a correctly signed command, the oldest first. CHECK is enough to stay.

## The code

Every cartridge has a code of twelve characters, printed on it: `K7QF-9M2X-P4TD`. The characters are
the digits and the capital letters without I, L, O and U; the dashes do not belong to the code. Anybody can
look at a cartridge (Status, Slot, DESCRIBE), but every other command has to be signed with the code:

`0`, number (4), signature (16), command

- The number is larger than that of the command before; Access has the last one.
- The signature is the first 16 bytes of HMAC-SHA-256. The key is the twelve characters, the message is
  challenge (from Access), number (4), command.

A command that is not signed correctly is refused with ATT error 0x80. To find out whether a code is right,
send CHECK and read Access again: the number has grown if the command was accepted.

What this protects:

- The code is never sent, and a recorded command is worthless: the challenge is new for every connection,
  the number for every command. The code has 60 random bits, too many to try out against a recording.
- The data of a file is not signed, but BEGIN is, and it has the file's SHA-256. Data from another connection
  than that of BEGIN is ignored.

What it does not protect:

- Nothing is encrypted. Who listens can see which file is sent.
- The answers are not signed. A device that pretends to be the cartridge can show a wrong status. What a
  cartridge really holds is seen by reading its chips.
- Whoever has seen the code can use it. So cover it with a seal that shows when it was lifted.

This is not Bluetooth's own pairing with a PIN on purpose. That is secure only if the PIN is a new one each
time: whoever records one pairing with a fixed PIN can calculate the PIN.

## Sending a file

1. BEGIN.
2. Data writes in order, each with the offset of its first byte. Use writes with response, or watch
   "received" in Status when writing without.
3. COMMIT. The file is only written to the cartridge if its SHA-256 matches, so a broken transfer
   leaves the cartridge as it was.

Other commands may run between BEGIN and COMMIT; the upload goes on meanwhile. ABORT, another BEGIN, and
data with a wrong offset or beyond the announced size end it. If that happens while another command runs,
Status keeps showing that command, "received" stops growing, and COMMIT fails.

## Status

| Byte | Meaning |
|---|---|
| 0 | protocol version, 2 |
| 1 | state: 0 idle, 1 receiving, 2 writing the cartridge, 3 verifying |
| 2 | progress, 0 to 100 |
| 3 | selected slot, 0 for none |
| 4 | last command |
| 5 | its result: 0 none, 1 running, 2 ok, 3 failed |
| 6 | number of commands started so far, wraps around after 255 |
| 7 to 10 | bytes of the file received |
| 11 ... | if failed: the reason as text |

The count tells whose result bytes 4 and 5 show: read it, send a command, and wait until it has grown
by one and the result is no longer "running". DESCRIBE and CHECK do not count, and neither does a command that
arrives while four others wait: that one is dropped.

## Slot

`slot, 0` for an empty slot. Otherwise: slot, 1, MMC1 control value, program size in KB, character size
in KB, SHA-256 of the file (32 bytes), name.
