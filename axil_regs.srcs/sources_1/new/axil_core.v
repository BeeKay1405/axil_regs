`timescale 1ns / 1ps
//==============================================================================
// axil_core.v  -  everything that is real logic (no Vivado IP inside)
//
//                 +--> test_sequencer --+
//   start_test -->|                     |--(mux: sequencer wins while busy)--> axil_master
//                 +--> cmd_bridge  -----+                                         |
//   uart_rx/tx ---^                                                    AXI4-Lite bus
//                                                                                 |
//                                                                         axil_slave_regs
//
// Who controls the master:
//   test_sequencer.busy = 1  ->  the sequencer's command wires reach the master
//   test_sequencer.busy = 0  ->  the cmd_bridge's command wires reach the master
// The master itself is unchanged: it only sees start/cmd_*/done.
//
// The 19 AXI signals are brought out as ports so top.v can connect the ILA.
//==============================================================================
module axil_core #(
    parameter integer CLKS_PER_BIT = 868,
    parameter integer TMO_CLKS     = 10_000_000
)(
    input  wire        ACLK,
    input  wire        ARESETn,

    // control / status (the VIO connects here)
    input  wire        start_test,
    output wire        busy, test_done, pass, fail,
    output wire [7:0]  err_count,
    output wire [2:0]  step,

    // UART to the PC
    input  wire        uart_rx_pin,
    output wire        uart_tx_pin,

    // debug view of the slave's registers (for the 7-segment display)
    input  wire [2:0]  dbg_sel,
    output wire [31:0] dbg_data,

    // AXI4-Lite bus (for the ILA)
    output wire [31:0] AWADDR, WDATA, ARADDR, RDATA,
    output wire [2:0]  AWPROT, ARPROT,
    output wire [3:0]  WSTRB,
    output wire [1:0]  BRESP, RRESP,
    output wire        AWVALID, AWREADY, WVALID, WREADY, BVALID, BREADY,
    output wire        ARVALID, ARREADY, RVALID, RREADY
);

    // command wires from each source, and the muxed set that goes to the master
    wire        seq_start, seq_wr;
    wire [31:0] seq_addr, seq_wdata;
    wire [3:0]  seq_wstrb;
    wire [1:0]  seq_order;

    wire        br_start, br_wr, br_start_test;
    wire [31:0] br_addr, br_wdata;
    wire [3:0]  br_wstrb;
    wire [1:0]  br_order;

    wire        start, cmd_wr, done;
    wire [31:0] cmd_addr, cmd_wdata, rd_data;
    wire [3:0]  cmd_wstrb;
    wire [1:0]  cmd_order, resp;

    assign start     = busy ? seq_start : br_start;
    assign cmd_wr    = busy ? seq_wr    : br_wr;
    assign cmd_addr  = busy ? seq_addr  : br_addr;
    assign cmd_wdata = busy ? seq_wdata : br_wdata;
    assign cmd_wstrb = busy ? seq_wstrb : br_wstrb;
    assign cmd_order = busy ? seq_order : br_order;

    // UART
    wire [7:0] rx_data, tx_data;
    wire       rx_valid, tx_valid, tx_busy;

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
        .clk(ACLK), .rst_n(ARESETn), .rx(uart_rx_pin), .data(rx_data), .valid(rx_valid));

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .clk(ACLK), .rst_n(ARESETn), .tx_data(tx_data), .tx_valid(tx_valid),
        .tx_busy(tx_busy), .tx(uart_tx_pin));

    cmd_bridge #(.TMO_CLKS(TMO_CLKS)) u_bridge (
        .clk(ACLK), .rst_n(ARESETn),
        .rx_data(rx_data), .rx_valid(rx_valid),
        .tx_data(tx_data), .tx_valid(tx_valid), .tx_busy(tx_busy),
        .seq_busy(busy), .pass(pass), .fail(fail), .test_done(test_done),
        .step(step), .err_count(err_count),
        .start(br_start), .cmd_wr(br_wr), .cmd_addr(br_addr), .cmd_wdata(br_wdata),
        .cmd_wstrb(br_wstrb), .cmd_order(br_order),
        .done(done), .rd_data(rd_data), .resp(resp),
        .start_test_pulse(br_start_test)
    );

    test_sequencer u_seq (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .start_test(start_test | br_start_test),
        .busy(busy), .test_done(test_done), .pass(pass), .fail(fail),
        .err_count(err_count), .step(step),
        .start(seq_start), .cmd_wr(seq_wr), .cmd_addr(seq_addr), .cmd_wdata(seq_wdata),
        .cmd_wstrb(seq_wstrb), .cmd_order(seq_order),
        .done(done), .rd_data(rd_data), .resp(resp)
    );

    axil_master u_master (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .start(start), .cmd_wr(cmd_wr), .cmd_addr(cmd_addr), .cmd_wdata(cmd_wdata),
        .cmd_wstrb(cmd_wstrb), .cmd_order(cmd_order),
        .done(done), .rd_data(rd_data), .resp(resp),
        .AWADDR(AWADDR), .AWPROT(AWPROT), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),   .WSTRB(WSTRB),   .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),   .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARPROT(ARPROT), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),   .RRESP(RRESP),   .RVALID(RVALID),   .RREADY(RREADY)
    );

    axil_slave_regs u_slave (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .AWADDR(AWADDR), .AWPROT(AWPROT), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),   .WSTRB(WSTRB),   .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),   .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARPROT(ARPROT), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),   .RRESP(RRESP),   .RVALID(RVALID),   .RREADY(RREADY),
        .dbg_sel(dbg_sel), .dbg_data(dbg_data)
    );

endmodule
