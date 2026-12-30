// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0
//
// Test bench of mapper.v.
//
//   1. Directed tests of what the loader's simulation cannot show: the
//      outputs to the flash chips and the PPU side, two writes in
//      consecutive cycles, and the cycles of the bench writer
//      (firmware/src/bench.toit).
//   2. With +trace=FILE instead: replays the CPU cycles that the Python model
//      (loader/sim/nes.py) recorded while the real loader ran, and compares
//      every register after every cycle, as far as the pins show it.
//
// The module under test is mapper.v or the model that jed2v.py makes from the
// fuse map; test.sh chooses.

`timescale 1ns/1ps

module mapper_tb;
    reg m2 = 0, romsel_n = 1, cpu_rw = 1, cpu_a13 = 0, cpu_a14 = 0;
    reg cpu_d0 = 0, cpu_d1 = 0, cpu_d2 = 0, d7_out = 0, d7_drive = 0;
    reg ppu_wr_n = 1, ppu_a10 = 0, ppu_a11 = 0, ppu_a12 = 0;
    reg link_miso = 0, link_ready = 0, link_attn = 0;
    wire cpu_d7 = d7_drive ? d7_out : 1'bz;
    wire chr_a12, chr_a13, chr_a14, chr_we_n, ciram_a10;
    wire slot0, slot1, slot2, slot3, prg_oe_n, prg_we_n;
    wire link_sck5, link_mosi5, link_cs5, cpld_aux5;

    mapper dut (.*);

    wire [3:0] slot = {slot3, slot2, slot1, slot0};
    wire [2:0] chr_high = {chr_a14, chr_a13, chr_a12};
    integer errors = 0;
    integer checks = 0;

    task expect1(input [255:0] name, input [7:0] got, input [7:0] want);
        begin
            checks = checks + 1;
            if (got !== want) begin
                errors = errors + 1;
                if (errors < 20) $display("FAIL %0s: got %h, want %h (time %0t)", name, got, want, $time);
            end
        end
    endtask

    // One CPU cycle.  d7_seen is what the data bus showed on bit 7 while M2 was high.
    reg d7_seen;
    reg prg_we_seen, prg_oe_seen;
    task cycle(input rw, input [15:0] addr, input [7:0] data);
        begin
            cpu_rw = rw;
            cpu_a13 = addr[13];
            cpu_a14 = addr[14];
            d7_drive = 0;
            #280;                       // M2 low: the address settles
            m2 = 1;
            #20 romsel_n = ~addr[15];   // the console's decoder is slower than M2
            if (!rw) begin
                {d7_out, cpu_d2, cpu_d1, cpu_d0} = {data[7], data[2:0]};
                d7_drive = 1;
            end
            #200;
            d7_seen = cpu_d7;
            prg_we_seen = prg_we_n;
            prg_oe_seen = prg_oe_n;
            #40 m2 = 0;
            #20 romsel_n = 1;
            #20;                        // the chip's outputs follow within 10 ns
        end
    endtask

    task write(input [15:0] addr, input [7:0] data);
        begin
            cycle(0, addr, data);
            cycle(1, 16'h0000, 0);      // the next opcode fetch
        end
    endtask

    task serial(input [15:0] addr, input [4:0] v);
        integer i;
        begin
            write(16'h8000, 8'h80);
            for (i = 0; i < 5; i = i + 1) write(addr, {7'b0, v[i]});
        end
    endtask

    // The bench writer: M2 and R/W come from shift registers, one latch per phase.
    task bench_write(input [15:0] addr, input [7:0] data);
        begin
            cpu_a13 = addr[13]; cpu_a14 = addr[14];
            {d7_out, cpu_d2, cpu_d1, cpu_d0} = {data[7], data[2:0]};
            d7_drive = 1;
            cpu_rw = 0; romsel_n = 1; m2 = 0;   #500;
            m2 = 1; romsel_n = ~addr[15];       #500;
            m2 = 0;                             #500;
            // The write is over although /ROMSEL is still low.
            expect1("PRG /WE after M2", prg_we_n, 1);
            romsel_n = 1;                       #500;
            cpu_rw = 1; cpu_a13 = 0; cpu_a14 = 0; #500;
            m2 = 1;                             #500;
            m2 = 0;                             #500;
            d7_drive = 0;
        end
    endtask

    task bench_serial(input [4:0] v);
        integer i;
        begin
            bench_write(16'h8000, 8'h80);
            for (i = 0; i < 5; i = i + 1) bench_write(16'hE000, {7'b0, v[i]});
        end
    endtask

    reg [1023:0] trace_name;
    integer file, n, line;
    integer t_rw, t_addr, t_data, t_attn, t_ready, t_miso;
    integer t_slot, t_we, t_run, t_sck, t_mosi, t_sel, t_ctl, t_chr0, t_chr1;
    reg [7:0] t_d7;

    task directed;
    begin
        // --- power-on state ------------------------------------------------
        #100;
        expect1("slot at power-on", slot, 0);
        expect1("run at power-on", cpld_aux5, 0);
        expect1("/CS at power-on", link_cs5, 1);
        expect1("PRG /WE at power-on", prg_we_n, 1);
        expect1("CHR /WE at power-on", chr_we_n, 1);
        expect1("SCK at power-on", link_sck5, 0);
        expect1("MOSI at power-on", link_mosi5, 0);
        ppu_a10 = 1; ppu_a11 = 1; #30;
        expect1("mirroring at power-on", ciram_a10, 0);
        // Five bits without a reset before them: the serial register was empty.
        // They select 4 KB banks, which shows both bank registers.
        write(16'h8000, 8'h00); write(16'h8000, 8'h00); write(16'h8000, 8'h00);
        write(16'h8000, 8'h00); write(16'h8000, 8'h01);
        ppu_a10 = 0; ppu_a11 = 0; ppu_a12 = 0; #30;
        expect1("bank 0 at power-on", chr_high, 0);
        ppu_a12 = 1; #30;
        expect1("bank 1 at power-on", chr_high, 0);
        expect1("still in the loader", {cpld_aux5, slot}, 0);

        // --- program flash outputs ---------------------------------------------
        cycle(1, 16'h8123, 0);
        expect1("PRG /OE on a read", prg_oe_seen, 0);
        expect1("PRG /WE on a read", prg_we_seen, 1);
        cycle(1, 16'h0123, 0);
        expect1("PRG /OE outside", prg_oe_seen, 1);
        cycle(0, 16'h8123, 8'h80);
        expect1("PRG /OE on a write", prg_oe_seen, 1);
        expect1("PRG /WE without enable", prg_we_seen, 1);
        cycle(1, 0, 0);
        serial(16'hE000, 5'h15);                // slot 5, write enable
        expect1("slot register", slot, 5);
        cycle(0, 16'hD555, 8'hAA);
        expect1("PRG /WE with enable", prg_we_seen, 0);
        cycle(0, 16'h0555, 8'hAA);
        expect1("PRG /WE outside the ROM", prg_we_seen, 1);
        cycle(1, 0, 0);
        ppu_wr_n = 0; #50;
        expect1("CHR /WE with enable", chr_we_n, 0);
        ppu_wr_n = 1; #50;
        expect1("CHR /WE idle", chr_we_n, 1);

        // --- character banks and mirroring --------------------------------------
        serial(16'hA000, 5'h05);
        serial(16'hC000, 5'h02);
        serial(16'h8000, 5'h10);                // 4 KB banks, one screen lower
        ppu_a12 = 0; #30; expect1("4K bank 0", chr_high, 5);
        ppu_a12 = 1; #30; expect1("4K bank 1", chr_high, 2);
        expect1("one screen, lower", ciram_a10, 0);
        serial(16'h8000, 5'h01);                // 8 KB banks, one screen upper
        ppu_a12 = 0; #30; expect1("8K bank, low half", chr_high, 4);
        ppu_a12 = 1; #30; expect1("8K bank, high half", chr_high, 5);
        expect1("one screen, upper", ciram_a10, 1);
        serial(16'h8000, 5'h02);
        ppu_a10 = 1; ppu_a11 = 0; #30; expect1("vertical", ciram_a10, 1);
        serial(16'h8000, 5'h03);
        #30; expect1("horizontal", ciram_a10, 0);
        ppu_a11 = 1; #30; expect1("horizontal", ciram_a10, 1);

        // --- two writes in consecutive cycles: "inc $FFFF" ----------------------
        serial(16'h8000, 5'h10);
        serial(16'hA000, 5'h03);
        write(16'hA000, 8'h01);                 // one bit is in the register
        cycle(1, 16'hFFFF, 0);
        cycle(0, 16'hFFFF, 8'hFF);              // resets
        cycle(0, 16'hFFFF, 8'h00);              // ignored
        cycle(1, 0, 0);
        write(16'hA000, 8'h00); write(16'hA000, 8'h01); write(16'hA000, 8'h01);
        write(16'hA000, 8'h00);
        ppu_a12 = 0;
        #30; expect1("bank unchanged after 4 bits", chr_high, 3);
        write(16'hA000, 8'h00);
        #30; expect1("bank after the fifth bit", chr_high, 6);

        // --- link register ----------------------------------------------------
        link_ready = 1; link_miso = 0;
        cycle(1, 16'h6000, 0);
        expect1("READY readable", d7_seen, 1);
        write(16'h6000, 8'h81);                 // /CS low, SCK high, MOSI 1
        expect1("SCK", link_sck5, 1);
        expect1("MOSI", link_mosi5, 1);
        expect1("/CS", link_cs5, 0);
        cycle(1, 16'h7ABC, 0);
        expect1("MISO readable", d7_seen, 0);
        link_miso = 1;
        cycle(1, 16'h6000, 0);
        expect1("MISO readable", d7_seen, 1);
        cycle(1, 16'h4000, 0);
        expect1("bus free at $4000", d7_seen, 1'bz);
        cycle(1, 16'hE000, 0);
        expect1("bus free at $E000", d7_seen, 1'bz);
        write(16'hE000, 8'h00);
        expect1("a ROM write is no link write", link_sck5, 1);

        // --- leaving loader mode, and what a game cannot do ----------------------
        write(16'h6000, 8'h06);
        expect1("run", cpld_aux5, 1);
        cycle(0, 16'hD555, 8'hAA);
        expect1("no PRG /WE in a game", prg_we_seen, 1);
        cycle(1, 0, 0);
        serial(16'hE000, 5'h1A);
        expect1("slot fixed in a game", slot, 5);
        ppu_wr_n = 0; #50;
        expect1("no CHR /WE in a game", chr_we_n, 1);
        ppu_wr_n = 1;
        write(16'h6000, 8'h81);
        expect1("no link in a game", link_sck5, 0);
        cycle(1, 16'h6000, 0);
        expect1("bus free at $6000 in a game", d7_seen, 1'bz);

        // --- take-over ----------------------------------------------------------
        link_attn = 1;
        cycle(1, 16'h8000, 0);
        expect1("not before the next cycle", slot, 5);
        cycle(1, 16'h8000, 0);
        expect1("slot 0 after ATTN", slot, 0);
        expect1("loader mode after ATTN", cpld_aux5, 0);
        serial(16'hE000, 5'h01);
        expect1("the loader's slot while ATTN is high", slot, 1);
        link_attn = 0;
        cycle(1, 0, 0); cycle(1, 0, 0);
        expect1("slot kept when ATTN falls", slot, 1);

        // --- the bench writer's cycles ------------------------------------------
        serial(16'hE000, 5'h00);
        bench_serial(5'h11);
        expect1("bench: slot register", slot, 1);
        cpu_rw = 0; cpu_a14 = 1; romsel_n = 0; m2 = 1; #50;
        expect1("bench: PRG /WE", prg_we_n, 0);
        m2 = 0; romsel_n = 1; cpu_rw = 1; #500;
        m2 = 1; #500; m2 = 0; #500;
        bench_serial(5'h00);
        expect1("bench: closed again", slot, 0);

    end
    endtask

    // Replays the cycles of the Python model, from power-on.  Everything is
    // checked at the pins, so that the model of the programmed chip can be
    // tested in the same way as mapper.v.
    reg [2:0] want_low, want_high;
    task replay;
    begin
        file = $fopen(trace_name, "r");
        if (file == 0) begin
            $display("cannot open the trace");
            $finish;
        end
        line = 0;
        #100;
        while (!$feof(file)) begin
            n = $fscanf(file, "%d %h %h %d %d %d %c %h %d %d %d %d %d %h %d %d\n",
                        t_rw, t_addr, t_data, t_attn, t_ready, t_miso, t_d7,
                        t_slot, t_we, t_run, t_sck, t_mosi, t_sel, t_ctl, t_chr0, t_chr1);
            if (n == 16) begin
                line = line + 1;
                link_attn = t_attn; link_ready = t_ready; link_miso = t_miso;
                cycle(t_rw, t_addr, t_data);
                if (t_d7 != "x") expect1("trace: link read", d7_seen, t_d7 == "1");
                expect1("trace: slot", slot, t_slot);
                expect1("trace: run", cpld_aux5, t_run);
                expect1("trace: SCK", link_sck5, t_sck);
                expect1("trace: MOSI", link_mosi5, t_mosi);
                expect1("trace: /CS", link_cs5, !t_sel);
                // The registers behind the PPU side, seen through the outputs.
                want_low  = t_ctl[4] ? t_chr0[2:0] : {t_chr0[2:1], 1'b0};
                want_high = t_ctl[4] ? t_chr1[2:0] : {t_chr0[2:1], 1'b1};
                ppu_a12 = 0; ppu_a10 = 1; ppu_a11 = 0; ppu_wr_n = 0; #30;
                expect1("trace: bank at $0000", chr_high, want_low);
                expect1("trace: mirroring, A10", ciram_a10, t_ctl[1] ? ~t_ctl[0] : t_ctl[0]);
                expect1("trace: CHR /WE", chr_we_n, !t_we);
                ppu_a12 = 1; ppu_a10 = 0; ppu_a11 = 1; ppu_wr_n = 1; #30;
                expect1("trace: bank at $1000", chr_high, want_high);
                expect1("trace: mirroring, A11", ciram_a10, t_ctl[1] ? t_ctl[0] : t_ctl[0]);
                expect1("trace: CHR /WE off", chr_we_n, 1);
                if (errors >= 20) begin
                    $display("stopped at trace line %0d", line);
                    $finish;
                end
            end
        end
        $display("trace: %0d cycles, %0d checks, %0d errors", line, checks, errors);
    end
    endtask

    initial begin
        if ($value$plusargs("trace=%s", trace_name))
            replay;
        else begin
            directed;
            $display("directed: %0d checks, %0d errors", checks, errors);
        end
        if (errors == 0) $display("ok");
        $finish;
    end
endmodule
