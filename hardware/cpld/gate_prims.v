// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0
//
// What the fitter's model of the programmed chip (mapper.vo) refers to but
// does not define: gates with the output as first port, and a D flip-flop
// with clock enable, asynchronous reset and set.  The flip-flop starts at 0,
// as the chip does after power-on.  The delays of the model are in mapper.vo.
// mapper.vo instantiates the flip-flop without an instance name, which only a
// primitive may do; test.sh gives it one.

module PRIM_DFFE (output reg Q, input D, input CLK, input AR, input AS, input CE);
    initial Q = 1'b0;
    always @(posedge CLK or posedge AR or posedge AS)
        if (AR) Q <= 1'b0;
        else if (AS) Q <= 1'b1;
        else if (CE) Q <= D;
endmodule

module BUF (output Q, input A); parameter TPD = 0; assign #TPD Q = A; endmodule
module INV (output Q, input A); parameter TPD = 0; assign #TPD Q = ~A; endmodule
module XOR2 (output Q, input A1, input A2); assign Q = A1 ^ A2; endmodule
module AND1 (output Q, input A1); parameter TPD = 0; assign #TPD Q = A1; endmodule
module AND2 (output Q, input A1, input A2); parameter TPD = 0; assign #TPD Q = A1 & A2; endmodule
module AND3 (output Q, input A1, input A2, input A3); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3; endmodule
module AND4 (output Q, input A1, input A2, input A3, input A4); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4; endmodule
module AND5 (output Q, input A1, input A2, input A3, input A4, input A5); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5; endmodule
module AND6 (output Q, input A1, input A2, input A3, input A4, input A5, input A6); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6; endmodule
module AND7 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7; endmodule
module AND8 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8; endmodule
module AND9 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9; endmodule
module AND10 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10; endmodule
module AND11 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11; endmodule
module AND12 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12; endmodule
module AND13 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13; endmodule
module AND14 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13, input A14); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13 & A14; endmodule
module AND15 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13, input A14, input A15); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13 & A14 & A15; endmodule
module AND16 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13, input A14, input A15, input A16); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13 & A14 & A15 & A16; endmodule
module AND17 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13, input A14, input A15, input A16, input A17); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13 & A14 & A15 & A16 & A17; endmodule
module AND18 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8, input A9, input A10, input A11, input A12, input A13, input A14, input A15, input A16, input A17, input A18); parameter TPD = 0; assign #TPD Q = A1 & A2 & A3 & A4 & A5 & A6 & A7 & A8 & A9 & A10 & A11 & A12 & A13 & A14 & A15 & A16 & A17 & A18; endmodule
module OR1 (output Q, input A1); assign Q = A1; endmodule
module OR2 (output Q, input A1, input A2); assign Q = A1 | A2; endmodule
module OR3 (output Q, input A1, input A2, input A3); assign Q = A1 | A2 | A3; endmodule
module OR4 (output Q, input A1, input A2, input A3, input A4); assign Q = A1 | A2 | A3 | A4; endmodule
module OR5 (output Q, input A1, input A2, input A3, input A4, input A5); assign Q = A1 | A2 | A3 | A4 | A5; endmodule
module OR6 (output Q, input A1, input A2, input A3, input A4, input A5, input A6); assign Q = A1 | A2 | A3 | A4 | A5 | A6; endmodule
module OR7 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7); assign Q = A1 | A2 | A3 | A4 | A5 | A6 | A7; endmodule
module OR8 (output Q, input A1, input A2, input A3, input A4, input A5, input A6, input A7, input A8); assign Q = A1 | A2 | A3 | A4 | A5 | A6 | A7 | A8; endmodule
