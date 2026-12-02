`timescale 1ns / 1ps
//==============================================================================
// uart_tx.v  -  8N1 UART transmitter
//
//   tx_valid   1-clock pulse with tx_data; ignored while tx_busy = 1
//   tx_busy    1 from the clock after tx_valid until the stop bit is finished
//==============================================================================
module uart_tx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] tx_data,
    input  wire       tx_valid,
    output reg        tx_busy,
    output wire       tx
);

    reg [9:0]  sh  = 10'h3FF;       // {stop, 8 data bits, start}, shifted out LSB first
    reg [3:0]  n;
    reg [15:0] cnt;

    initial tx_busy = 1'b0;

    assign tx = tx_busy ? sh[0] : 1'b1;

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_busy <= 1'b0;
            cnt     <= 16'd0;
            n       <= 4'd0;
        end else if (!tx_busy) begin
            if (tx_valid) begin
                sh      <= {1'b1, tx_data, 1'b0};
                tx_busy <= 1'b1;
                n       <= 4'd0;
                cnt     <= 16'd0;
            end
        end else begin
            if (cnt == CLKS_PER_BIT - 1) begin
                cnt <= 16'd0;
                sh  <= {1'b1, sh[9:1]};
                if (n == 4'd9) tx_busy <= 1'b0;             // 10 bits sent
                else           n <= n + 4'd1;
            end else
                cnt <= cnt + 16'd1;
        end
    end

endmodule
