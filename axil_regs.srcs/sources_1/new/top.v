`timescale 1ns / 1ps
//==============================================================================
// top.v  -  FPGA wrapper for the Basys-3
//
//   axil_core : sequencer + UART command bridge + master + slave (all our RTL)
//   vio_0     : start_test / rst_req out, pass / fail / err_count / busy /
//               test_done / step in
//   ila_0     : watches all 19 AXI signals + step (never drives anything)
//   LEDs      : the 16 LEDs show bits straight from the slave's register bank
//               sw[15] = 0 : register view
//                   sw[2:0] = which register (0-3 = A[0..3], 4-7 = B[0..3])
//                   sw[3]   = 0 bits 15..0 / 1 bits 31..16   (led[15] = MSB of the half)
//               sw[15] = 1 : status view
//                   led[15]=pass led[14]=fail led[13]=busy led[12]=test_done
//                   led[10:8]=step  led[7:0]=err_count
//
// Ports: clk (100 MHz), sw[15:0], led[15:0],
//        uart_rx / uart_tx (USB cable to the PC)
// Reset: ARESETn is held low for 16 clocks after configuration, and also
//        whenever the VIO output rst_req is 1. vio_0 and ila_0 run on clk
//        directly, so they stay alive while the AXI logic is in reset.
//==============================================================================
module top (
    input  wire       clk,
    input  wire [15:0] sw,
    output wire [15:0] led,
    input  wire       uart_rx,
    output wire       uart_tx
);

    //--------------------------------------------------------------------------
    // Reset
    //--------------------------------------------------------------------------
    reg [4:0] por_cnt = 5'd0;                   // power-on counter (FPGA init value)
    always @(posedge clk)
        if (por_cnt != 5'd31) por_cnt <= por_cnt + 5'd1;

    wire start_test;                            // from VIO
    wire rst_req;                               // from VIO, active high

    wire ACLK    = clk;
    wire ARESETn = por_cnt[4] & ~rst_req;       // low for the first 16 clocks

    //--------------------------------------------------------------------------
    // Core
    //--------------------------------------------------------------------------
    wire        busy, test_done, pass, fail;
    wire [7:0]  err_count;
    wire [2:0]  step;
    wire [31:0] dbg_data;

    wire [31:0] AWADDR, WDATA, ARADDR, RDATA;
    wire [2:0]  AWPROT, ARPROT;
    wire [3:0]  WSTRB;
    wire [1:0]  BRESP, RRESP;
    wire        AWVALID, AWREADY, WVALID, WREADY, BVALID, BREADY;
    wire        ARVALID, ARREADY, RVALID, RREADY;

    axil_core u_core (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .start_test(start_test),
        .busy(busy), .test_done(test_done), .pass(pass), .fail(fail),
        .err_count(err_count), .step(step),
        .uart_rx_pin(uart_rx), .uart_tx_pin(uart_tx),
        .dbg_sel(sw[2:0]), .dbg_data(dbg_data),
        .AWADDR(AWADDR), .AWPROT(AWPROT), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),   .WSTRB(WSTRB),   .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),   .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARPROT(ARPROT), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),   .RRESP(RRESP),   .RVALID(RVALID),   .RREADY(RREADY)
    );

    //--------------------------------------------------------------------------
    // LEDs: register bits (real hardware values) or core status
    //--------------------------------------------------------------------------
    wire [15:0] reg_half = sw[3] ? dbg_data[31:16] : dbg_data[15:0];
    wire [15:0] status_w = {pass, fail, busy, test_done, 1'b0, step, err_count};

    assign led = sw[15] ? status_w : reg_half;

    //--------------------------------------------------------------------------
    // VIO  (instantiation copied from vio_0.veo)
    //--------------------------------------------------------------------------
    vio_0 u_vio (
        .clk(clk),
        .probe_in0(pass),          // [0:0]
        .probe_in1(fail),          // [0:0]
        .probe_in2(err_count),     // [7:0]
        .probe_in3(busy),          // [0:0]
        .probe_in4(test_done),     // [0:0]
        .probe_in5(step),          // [2:0]
        .probe_out0(start_test),   // [0:0]
        .probe_out1(rst_req)       // [0:0]
    );

    //--------------------------------------------------------------------------
    // ILA  (instantiation copied from ila_0.veo)
    //--------------------------------------------------------------------------
    ila_0 u_ila (
        .clk(clk),
        .probe0({AWVALID, AWREADY, WVALID, WREADY, BVALID, BREADY,
                 ARVALID, ARREADY, RVALID, RREADY}),     // [9:0]
        .probe1(AWADDR),                                 // [31:0]
        .probe2(WDATA),                                  // [31:0]
        .probe3(ARADDR),                                 // [31:0]
        .probe4(RDATA),                                  // [31:0]
        .probe5({WSTRB, BRESP, RRESP}),                  // [7:0]
        .probe6({AWPROT, ARPROT}),                       // [5:0]
        .probe7(step)                                    // [2:0]
    );

endmodule
