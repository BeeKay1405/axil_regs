`timescale 1ns / 1ps
//==============================================================================
// uart_rx.v  -  8N1 UART receiver
//
//   rx          serial input (idle = 1), asynchronous, so it is synchronised here
//   data/valid  valid is a 1-clock pulse when a byte has arrived
//
// CLKS_PER_BIT = clock frequency / baud rate (100 MHz / 115200 = 868).
// Each bit is sampled in the middle of its bit time.
//==============================================================================
module uart_rx #(
    parameter integer CLKS_PER_BIT = 868
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid
);

    localparam [1:0] S_IDLE = 2'd0, S_START = 2'd1, S_DATA = 2'd2, S_STOP = 2'd3;

    reg [1:0]  state = S_IDLE;
    reg        rx_s1 = 1'b1, rx_s2 = 1'b1;      // 2-flop synchroniser
    reg [15:0] cnt;
    reg [2:0]  bit_i;
    reg [7:0]  sh;

    always @(posedge clk) begin
        rx_s1 <= rx;
        rx_s2 <= rx_s1;
        valid <= 1'b0;

        if (!rst_n) begin
            state <= S_IDLE;
            cnt   <= 16'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    cnt <= 16'd0;
                    if (!rx_s2) state <= S_START;           // falling edge = start bit
                end

                S_START: begin                              // check again in the middle
                    if (cnt == (CLKS_PER_BIT/2 - 1)) begin
                        cnt <= 16'd0;
                        if (!rx_s2) begin
                            bit_i <= 3'd0;
                            state <= S_DATA;
                        end else
                            state <= S_IDLE;                // glitch, not a real start bit
                    end else
                        cnt <= cnt + 16'd1;
                end

                S_DATA: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt <= 16'd0;
                        sh  <= {rx_s2, sh[7:1]};            // LSB first
                        if (bit_i == 3'd7) state <= S_STOP;
                        else               bit_i <= bit_i + 3'd1;
                    end else
                        cnt <= cnt + 16'd1;
                end

                S_STOP: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt   <= 16'd0;
                        data  <= sh;
                        valid <= 1'b1;
                        state <= S_IDLE;
                    end else
                        cnt <= cnt + 16'd1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
