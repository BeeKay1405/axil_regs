`timescale 1ns / 1ps
//==============================================================================
// cmd_bridge.v  -  turns UART packets from the PC into master commands
//
// It drives exactly the same command interface that test_sequencer drives
// (start, cmd_wr, cmd_addr, cmd_wdata, cmd_wstrb, cmd_order), so the master
// does not know or care who is asking.
//
// Packet PC -> FPGA (11 bytes, multi-byte fields big-endian):
//   [0]     0xA5                      sync byte
//   [1]     ctrl   bit0   1 = write, 0 = read
//                  bits2:1 AW/W order  00 together, 01 AW first, 10 W first
//                  bit6   1 = status request only
//                  bit7   1 = start the built-in self-test
//   [2]     wstrb  (low 4 bits)
//   [3..6]  address
//   [7..10] write data
//
// Reply FPGA -> PC (6 bytes):
//   [0]     0x5A
//   [1]     read/write: {000000, resp}   resp 00 OKAY, 10 SLVERR, 11 = rejected
//                                        (self-test was running)
//           status    : {pass, fail, busy, test_done, 0, step[2:0]}
//   [2..5]  read: read data   status: {24'd0, err_count}   write: 0
//
// Safety: a half-received packet is dropped after TMO_CLKS clocks of silence,
// and bytes that do not start with 0xA5 are ignored, so the link resynchronises.
//==============================================================================
module cmd_bridge #(
    parameter integer TMO_CLKS = 10_000_000          // 100 ms at 100 MHz
)(
    input  wire        clk,
    input  wire        rst_n,

    // UART byte interface
    input  wire [7:0]  rx_data,
    input  wire        rx_valid,
    output reg  [7:0]  tx_data,
    output reg         tx_valid,
    input  wire        tx_busy,

    // status of the test sequencer (for the status reply and the arbitration)
    input  wire        seq_busy,
    input  wire        pass,
    input  wire        fail,
    input  wire        test_done,
    input  wire [2:0]  step,
    input  wire [7:0]  err_count,

    // command interface to the master
    output reg         start,
    output reg         cmd_wr,
    output reg  [31:0] cmd_addr,
    output reg  [31:0] cmd_wdata,
    output reg  [3:0]  cmd_wstrb,
    output reg  [1:0]  cmd_order,
    input  wire        done,
    input  wire [31:0] rd_data,
    input  wire [1:0]  resp,

    // pulse that starts the self-test (OR-ed with the VIO start_test in the core)
    output reg         start_test_pulse
);

    localparam [2:0] B_RX = 3'd0, B_DECIDE = 3'd1, B_WAIT = 3'd2,
                     B_TX_LOAD = 3'd3, B_TX_GAP = 3'd4, B_TX_WAIT = 3'd5;

    reg [2:0]  state = B_RX;
    reg [3:0]  idx   = 4'd0;           // which byte of the packet comes next
    reg [7:0]  ctrl;
    reg [31:0] tmo;

    reg [47:0] txv;                    // the 6 reply bytes, byte 0 in the top
    reg [2:0]  tx_i;

    wire [7:0] status_byte = {pass, fail, seq_busy, test_done, 1'b0, step};

    always @(posedge clk) begin
        start            <= 1'b0;
        start_test_pulse <= 1'b0;
        tx_valid         <= 1'b0;

        if (!rst_n) begin
            state <= B_RX;
            idx   <= 4'd0;
            tmo   <= 32'd0;
        end else begin
            case (state)
                //--------------------------------------------------------------
                B_RX: begin
                    if (rx_valid) begin
                        tmo <= 32'd0;
                        case (idx)
                            4'd0:  if (rx_data == 8'hA5) idx <= 4'd1;
                            4'd1:  begin ctrl <= rx_data;                idx <= 4'd2; end
                            4'd2:  begin cmd_wstrb <= rx_data[3:0];      idx <= 4'd3; end
                            4'd3:  begin cmd_addr[31:24] <= rx_data;     idx <= 4'd4; end
                            4'd4:  begin cmd_addr[23:16] <= rx_data;     idx <= 4'd5; end
                            4'd5:  begin cmd_addr[15:8]  <= rx_data;     idx <= 4'd6; end
                            4'd6:  begin cmd_addr[7:0]   <= rx_data;     idx <= 4'd7; end
                            4'd7:  begin cmd_wdata[31:24] <= rx_data;    idx <= 4'd8; end
                            4'd8:  begin cmd_wdata[23:16] <= rx_data;    idx <= 4'd9; end
                            4'd9:  begin cmd_wdata[15:8]  <= rx_data;    idx <= 4'd10; end
                            4'd10: begin cmd_wdata[7:0]   <= rx_data;
                                         idx <= 4'd0; state <= B_DECIDE; end
                            default: idx <= 4'd0;
                        endcase
                    end else if (idx != 4'd0) begin
                        if (tmo == TMO_CLKS) begin idx <= 4'd0; tmo <= 32'd0; end   // resync
                        else                 tmo <= tmo + 32'd1;
                    end
                end

                //--------------------------------------------------------------
                B_DECIDE: begin
                    cmd_wr    <= ctrl[0];
                    cmd_order <= ctrl[2:1];
                    if (ctrl[7]) begin                       // start self-test
                        start_test_pulse <= 1'b1;
                        txv   <= {8'h5A, status_byte, 24'd0, err_count};
                        tx_i  <= 3'd0;
                        state <= B_TX_LOAD;
                    end else if (ctrl[6]) begin              // status only
                        txv   <= {8'h5A, status_byte, 24'd0, err_count};
                        tx_i  <= 3'd0;
                        state <= B_TX_LOAD;
                    end else if (seq_busy) begin             // self-test owns the master
                        txv   <= {8'h5A, 6'd0, 2'b11, 32'd0};
                        tx_i  <= 3'd0;
                        state <= B_TX_LOAD;
                    end else begin                           // normal read / write
                        start <= 1'b1;                       // cmd_* are stable from now on
                        state <= B_WAIT;
                    end
                end

                //--------------------------------------------------------------
                B_WAIT: begin
                    if (done) begin
                        txv   <= {8'h5A, 6'd0, resp, (cmd_wr ? 32'd0 : rd_data)};
                        tx_i  <= 3'd0;
                        state <= B_TX_LOAD;
                    end
                end

                //--------------------------------------------------------------
                B_TX_LOAD: begin                             // hand one byte to the UART
                    if (!tx_busy) begin
                        tx_data  <= txv[47:40];
                        tx_valid <= 1'b1;
                        txv      <= {txv[39:0], 8'h00};
                        state    <= B_TX_GAP;
                    end
                end
                B_TX_GAP: state <= B_TX_WAIT;                // let tx_busy rise
                B_TX_WAIT: begin
                    if (!tx_busy) begin
                        if (tx_i == 3'd5) state <= B_RX;     // all 6 bytes sent
                        else begin
                            tx_i  <= tx_i + 3'd1;
                            state <= B_TX_LOAD;
                        end
                    end
                end

                default: state <= B_RX;
            endcase
        end
    end

    initial begin
        start = 1'b0; start_test_pulse = 1'b0; tx_valid = 1'b0; tx_data = 8'd0;
        cmd_wr = 1'b0; cmd_addr = 32'd0; cmd_wdata = 32'd0; cmd_wstrb = 4'd0; cmd_order = 2'd0;
    end

endmodule
