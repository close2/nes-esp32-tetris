// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
The GPIO numbers of the ESP32 on the board, revision A.

They follow the GPIO table in hardware/gen/design.py.
*/

// The link to the loader, through the CPLD.
LINK-SCK   ::= 18
LINK-MOSI  ::= 23  // From the NES.
LINK-MISO  ::= 19  // To the NES.
LINK-CS    ::= 5
LINK-READY ::= 21
LINK-ATTN  ::= 22
CPLD-AUX   ::= 14  // High while the mapper is in game mode.

/** The clock of the console's CPU through a divider: toggles while a console runs. */
M2-SENSE ::= 34

// The shift registers that stand in for the console on the bench.
SR-DATA  ::= 25
SR-CLK   ::= 26
SR-LATCH ::= 27
/** High switches the shift register outputs on, if jumper JP1 is closed. */
PROG-EN  ::= 13

// The programming port of the CPLD.
CPLD-TCK ::= 16
CPLD-TMS ::= 17
CPLD-TDI ::= 4
CPLD-TDO ::= 35

I2C-SDA ::= 32
I2C-SCL ::= 33
LED     ::= 2
