// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0
//
// The mapper of the cartridge, for the ATF1504AS (U5).
//
// For a game it is the part of Nintendo's MMC1 that Tetris uses (Dr. Mario too, unchecked):
// the serial register, screen mirroring and two character banks.  For the
// loader it adds the slot register, the flash write enable and the link to
// the ESP32.  docs/design.md has the description.
//
// The port names are the net names of hardware/gen/design.py (CPLD_PINS),
// in lower case.  check_pins.py compares them.
//
// All registers are clocked by the falling edge of M2, when the CPU's write
// data are valid.  /ROMSEL is derived from M2 inside the console and follows
// it by some 20 ns, so at that edge it still shows the address of the cycle.
// The registers are 0 after power-on (the CPLD does that itself), which is:
// loader mode, slot 0, no flash writes, link idle.

module mapper (
    input  wire m2,
    input  wire romsel_n,       // low: the CPU addresses $8000-$FFFF
    input  wire cpu_rw,         // low: write
    input  wire cpu_a13,
    input  wire cpu_a14,
    input  wire cpu_d0,
    input  wire cpu_d1,
    input  wire cpu_d2,
    inout  wire cpu_d7,

    input  wire ppu_wr_n,
    input  wire ppu_a10,
    input  wire ppu_a11,
    input  wire ppu_a12,
    output wire chr_a12,
    output wire chr_a13,
    output wire chr_a14,
    output wire chr_we_n,
    output wire ciram_a10,

    output wire slot0,
    output wire slot1,
    output wire slot2,
    output wire slot3,
    output wire prg_oe_n,
    output wire prg_we_n,

    output wire link_sck5,
    output wire link_mosi5,     // to the ESP32
    output wire link_cs5,
    input  wire link_miso,      // from the ESP32
    input  wire link_ready,
    input  wire link_attn,
    output wire cpld_aux5       // high: a game runs
);
    // The five bits of a serial write.  A one marks how many have arrived;
    // it is stored inverted in bit 4 so that power-on gives 10000.
    reg  [4:0] shift_x  = 5'b0;
    wire [4:0] shift    = shift_x ^ 5'b10000;
    wire [4:0] value    = {cpu_d0, shift[4:1]};

    reg        chr_4k   = 1'b0;     // MMC1 control bit 4
    reg  [1:0] mirror   = 2'b0;     // MMC1 control bits 1, 0
    reg  [2:0] chr0     = 3'b0;
    reg  [2:0] chr1     = 3'b0;
    reg  [3:0] slot     = 4'b0;
    reg        we       = 1'b0;     // flash writes allowed
    reg        run      = 1'b0;     // 0: loader mode
    reg        sck      = 1'b0;
    reg        mosi     = 1'b0;
    reg        sel      = 1'b0;     // 1: /CS of the link is low
    reg        attn_s   = 1'b0;
    reg        attn_d   = 1'b0;
    reg        prev_write = 1'b0;

    wire rom_write  = ~cpu_rw & ~romsel_n;
    // $6000-$7FFF: the link register, only in loader mode.
    wire link_addr  = romsel_n & cpu_a14 & cpu_a13 & ~run;

    always @(negedge m2) begin
        // Like the MMC1: of two writes in consecutive cycles only the first
        // counts.  Tetris resets its mapper with "inc $FFFF", which writes twice.
        if (rom_write & ~prev_write) begin
            if (cpu_d7)
                shift_x <= 5'b0;
            else if (shift[0]) begin
                shift_x <= 5'b0;
                case ({cpu_a14, cpu_a13})
                    2'b00: begin chr_4k <= value[4]; mirror <= value[1:0]; end
                    2'b01: chr0 <= value[2:0];
                    2'b10: chr1 <= value[2:0];
                    2'b11: if (~run) begin slot <= value[3:0]; we <= value[4]; end
                endcase
            end else
                shift_x <= value ^ 5'b10000;
        end

        if (~cpu_rw & link_addr) begin
            mosi <= cpu_d0;
            sel  <= ~cpu_d1;
            sck  <= cpu_d7;
            if (cpu_d2) begin
                run <= 1'b1;
                we  <= 1'b0;
            end
        end

        // The take-over: ATTN rose.
        if (attn_s & ~attn_d) begin
            run  <= 1'b0;
            slot <= 4'b0;
            we   <= 1'b0;
        end
        attn_d <= attn_s;
        attn_s <= link_attn;
        prev_write <= ~cpu_rw;
    end

    assign {slot3, slot2, slot1, slot0} = slot;

    // The program flash is selected by /ROMSEL itself.  A write ends with M2
    // and not only with /ROMSEL, which comes later: the CPU holds its data
    // for just a few tens of ns.
    assign prg_oe_n = ~(~romsel_n & cpu_rw);
    assign prg_we_n = ~(we & m2 & ~romsel_n & ~cpu_rw);

    // The character flash is selected by PPU A13 and read by PPU /RD itself.
    assign chr_we_n = ~(we & ~ppu_wr_n);
    wire [2:0] bank = ppu_a12 ? chr1 : chr0;
    assign chr_a12 = chr_4k ? bank[0] : ppu_a12;
    assign chr_a13 = chr_4k ? bank[1] : chr0[1];
    assign chr_a14 = chr_4k ? bank[2] : chr0[2];

    // 0: one screen, lower.  1: one screen, upper.  2: vertical.  3: horizontal.
    assign ciram_a10 = mirror[1] ? (mirror[0] ? ppu_a11 : ppu_a10) : mirror[0];

    assign link_sck5  = sck;
    assign link_mosi5 = mosi;
    assign link_cs5   = ~sel;
    assign cpld_aux5  = run;

    // Reading the link register: READY between transactions, MISO in one.
    assign cpu_d7 = (m2 & cpu_rw & link_addr) ? (sel ? link_miso : link_ready) : 1'bz;
endmodule

// Pin assignment, written by check_pins.py from ../gen/design.py.
//
//PIN: CHIP "mapper" ASSIGNED TO AN TQFP44
//PIN: ppu_a10    : 2
//PIN: ppu_a11    : 3
//PIN: ppu_a12    : 5
//PIN: chr_a12    : 6
//PIN: chr_a13    : 8
//PIN: chr_a14    : 10
//PIN: chr_we_n   : 11
//PIN: ciram_a10  : 12
//PIN: slot0      : 13
//PIN: slot1      : 14
//PIN: slot2      : 15
//PIN: slot3      : 18
//PIN: cpu_d0     : 19
//PIN: cpu_d1     : 20
//PIN: cpu_d7     : 21
//PIN: cpu_a13    : 22
//PIN: cpu_a14    : 23
//PIN: prg_oe_n   : 25
//PIN: prg_we_n   : 27
//PIN: link_sck5  : 28
//PIN: link_mosi5 : 30
//PIN: link_cs5   : 31
//PIN: link_miso  : 33
//PIN: link_ready : 34
//PIN: link_attn  : 35
//PIN: m2         : 37
//PIN: romsel_n   : 38
//PIN: cpu_rw     : 39
//PIN: ppu_wr_n   : 40
//PIN: cpld_aux5  : 42
//PIN: cpu_d2     : 43
