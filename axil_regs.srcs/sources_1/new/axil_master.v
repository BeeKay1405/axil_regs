`timescale 1ns / 1ps
//==============================================================================
// axil_master.v  -  AXI4-Lite master: turns ONE command into ONE read or write
//
// Command side (from test_sequencer):
//   start      1-cycle pulse, only accepted while idle
//   cmd_wr     1 = write, 0 = read
//   cmd_addr, cmd_wdata, cmd_wstrb
//   cmd_order  write only:  00 = AW and W together
//                           01 = AW first, W one cycle later
//                           10 = W first, AW one cycle later
//   done       1 cycle when the result is ready
//   rd_data    read data (valid with done, after a read)
//   resp       BRESP (write) or RRESP (read), valid with done
//
// FSM:  IDLE -> WR_SEND -> WR_RESP -> DONE -> IDLE
//       IDLE -> RD_ADDR -> RD_DATA -> DONE -> IDLE
//
// AXI rules kept (Arm IHI 0022E):
//   - VALID never waits for READY. The AW/W skew comes from the command
//     (order), counted in clock cycles, never from AWREADY / WREADY.
//   - VALID and payload stay stable until the handshake.
//   - All VALIDs are low in reset and in IDLE / DONE.
//==============================================================================
module axil_master (
    input  wire        ACLK,
    input  wire        ARESETn,

    // command interface
    input  wire        start,
    input  wire        cmd_wr,
    input  wire [31:0] cmd_addr,
    input  wire [31:0] cmd_wdata,
    input  wire [3:0]  cmd_wstrb,
    input  wire [1:0]  cmd_order,
    output wire        done,
    output reg  [31:0] rd_data,
    output reg  [1:0]  resp,

    // AW: write address channel
    output wire [31:0] AWADDR,
    output wire [2:0]  AWPROT,
    output wire        AWVALID,
    input  wire        AWREADY,

    // W: write data channel
    output wire [31:0] WDATA,
    output wire [3:0]  WSTRB,
    output wire        WVALID,
    input  wire        WREADY,

    // B: write response channel
    input  wire [1:0]  BRESP,
    input  wire        BVALID,
    output wire        BREADY,

    // AR: read address channel
    output wire [31:0] ARADDR,
    output wire [2:0]  ARPROT,
    output wire        ARVALID,
    input  wire        ARREADY,

    // R: read data channel
    input  wire [31:0] RDATA,
    input  wire [1:0]  RRESP,
    input  wire        RVALID,
    output wire        RREADY
);

    localparam [2:0] IDLE    = 3'd0,
                     WR_SEND = 3'd1,   // AW and W
                     WR_RESP = 3'd2,   // wait for B
                     RD_ADDR = 3'd3,   // AR
                     RD_DATA = 3'd4,   // wait for R
                     DONE    = 3'd5;

    reg [2:0]  state;

    // command registers: held stable for the whole transaction
    reg [31:0] addr_q;
    reg [31:0] wdata_q;
    reg [3:0]  wstrb_q;
    reg [1:0]  order_q;

    reg        aw_done;     // AW handshake finished
    reg        w_done;      // W  handshake finished
    reg        late;        // 0 in the first cycle of WR_SEND, 1 afterwards

    // order skew: set by the command only, never by READY
    wire aw_go = (order_q != 2'b10) | late;   // 10 = W first, so AW waits one cycle
    wire w_go  = (order_q != 2'b01) | late;   // 01 = AW first, so W waits one cycle

    assign AWVALID = (state == WR_SEND) & ~aw_done & aw_go;
    assign WVALID  = (state == WR_SEND) & ~w_done  & w_go;
    assign BREADY  = (state == WR_RESP);
    assign ARVALID = (state == RD_ADDR);
    assign RREADY  = (state == RD_DATA);
    assign done    = (state == DONE);

    assign AWADDR = addr_q;
    assign ARADDR = addr_q;
    assign WDATA  = wdata_q;
    assign WSTRB  = wstrb_q;
    assign AWPROT = 3'b000;
    assign ARPROT = 3'b000;

    wire aw_hs = AWVALID & AWREADY;
    wire w_hs  = WVALID  & WREADY;

    always @(posedge ACLK) begin
        if (!ARESETn) begin
            state   <= IDLE;
            addr_q  <= 32'd0;
            wdata_q <= 32'd0;
            wstrb_q <= 4'd0;
            order_q <= 2'b00;
            aw_done <= 1'b0;
            w_done  <= 1'b0;
            late    <= 1'b0;
            rd_data <= 32'd0;
            resp    <= 2'b00;
        end else begin
            case (state)
                IDLE: begin
                    aw_done <= 1'b0;
                    w_done  <= 1'b0;
                    late    <= 1'b0;
                    if (start) begin
                        addr_q  <= cmd_addr;
                        wdata_q <= cmd_wdata;
                        wstrb_q <= cmd_wstrb;
                        order_q <= cmd_order;
                        state   <= cmd_wr ? WR_SEND : RD_ADDR;
                    end
                end

                WR_SEND: begin
                    late <= 1'b1;
                    if (aw_hs) aw_done <= 1'b1;
                    if (w_hs)  w_done  <= 1'b1;
                    if ((aw_done | aw_hs) & (w_done | w_hs))
                        state <= WR_RESP;
                end

                WR_RESP: begin                      // BREADY = 1
                    if (BVALID) begin
                        resp  <= BRESP;
                        state <= DONE;
                    end
                end

                RD_ADDR: begin                      // ARVALID = 1
                    if (ARREADY) state <= RD_DATA;
                end

                RD_DATA: begin                      // RREADY = 1
                    if (RVALID) begin
                        rd_data <= RDATA;
                        resp    <= RRESP;
                        state   <= DONE;
                    end
                end

                DONE: state <= IDLE;                // done = 1 for this one cycle

                default: state <= IDLE;
            endcase
        end
    end

endmodule
