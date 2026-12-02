`timescale 1ns / 1ps
//==============================================================================
// seg7.v  -  4-digit multiplexed 7-segment driver (Basys-3: common anode,
//            segments and digit enables are ACTIVE LOW)
//
//   value[15:0]  shown as four hex digits, value[15:12] on the left
//   seg[6:0]     {g,f,e,d,c,b,a}, 0 = lit
//   an[3:0]      0 = digit on (an[0] is the rightmost digit)
//
// Only one digit is on at a time; the digits are switched fast enough (about
// 400 Hz per digit with REFRESH_BITS = 18) that all four look lit.
//==============================================================================
module seg7 #(
    parameter integer REFRESH_BITS = 18
)(
    input  wire        clk,
    input  wire [15:0] value,
    output reg  [6:0]  seg,
    output reg  [3:0]  an,
    output wire        dp
);

    reg [REFRESH_BITS-1:0] refresh = 0;
    always @(posedge clk) refresh <= refresh + 1'b1;

    wire [1:0] sel = refresh[REFRESH_BITS-1:REFRESH_BITS-2];

    reg [3:0] nib;
    always @* begin
        case (sel)
            2'd0: begin nib = value[3:0];   an = 4'b1110; end
            2'd1: begin nib = value[7:4];   an = 4'b1101; end
            2'd2: begin nib = value[11:8];  an = 4'b1011; end
            default: begin nib = value[15:12]; an = 4'b0111; end
        endcase
    end

    always @* begin
        case (nib)                      //  gfedcba  (0 = segment on)
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            4'hA: seg = 7'b0001000;
            4'hB: seg = 7'b0000011;
            4'hC: seg = 7'b1000110;
            4'hD: seg = 7'b0100001;
            4'hE: seg = 7'b0000110;
            default: seg = 7'b0001110;  // F
        endcase
    end

    assign dp = 1'b1;                   // decimal point off

endmodule
