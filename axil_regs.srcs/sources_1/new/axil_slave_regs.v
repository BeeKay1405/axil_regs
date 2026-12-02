`timescale 1ns / 1ps
//==============================================================================
// axil_slave_regs.v  -  AXI4-Lite slave, 8 x 32-bit registers
//
//   0x00 A[0]   0x04 A[1]   0x08 A[2]   0x0C A[3]    (source)
//   0x10 B[0]   0x14 B[1]   0x18 B[2]   0x1C B[3]    (destination)
//
//   ADDR[4:2]  = register index
//   ADDR[31:5] must be 0, ADDR[1:0] must be 00, otherwise SLVERR
//   (write: nothing is written, read: RDATA = 0)
//
// Write side : W_IDLE, HAVE_ADDR, HAVE_DATA, W_WRITE, W_RESP
// Read side  : R_IDLE, R_VALID
// All outputs come from state registers (no input-to-output path).
// Signal names follow the AXI4-Lite spec (Arm IHI 0022E).
//==============================================================================
module axil_slave_regs (
    input  wire        ACLK,
    input  wire        ARESETn,

    // AW: write address channel
    input  wire [31:0] AWADDR,
    input  wire [2:0]  AWPROT,      // not used (master ties it to 000)
    input  wire        AWVALID,
    output wire        AWREADY,

    // W: write data channel
    input  wire [31:0] WDATA,
    input  wire [3:0]  WSTRB,
    input  wire        WVALID,
    output wire        WREADY,

    // B: write response channel
    output reg  [1:0]  BRESP,
    output wire        BVALID,
    input  wire        BREADY,

    // AR: read address channel
    input  wire [31:0] ARADDR,
    input  wire [2:0]  ARPROT,      // not used (master ties it to 000)
    input  wire        ARVALID,
    output wire        ARREADY,

    // R: read data channel
    output reg  [31:0] RDATA,
    output reg  [1:0]  RRESP,
    output wire        RVALID,
    input  wire        RREADY,

    // read-only debug view of the register bank (not part of AXI)
    input  wire [2:0]  dbg_sel,     // which register: 0-3 = A[0..3], 4-7 = B[0..3]
    output wire [31:0] dbg_data     // that register's stored value
);

    localparam [1:0] OKAY   = 2'b00;
    localparam [1:0] SLVERR = 2'b10;

    // register bank: index 0-3 = A[0..3], index 4-7 = B[0..3]
    reg [31:0] bank [0:7];
    assign dbg_data = bank[dbg_sel];   // debug view: plain read, never changes the bank

    //--------------------------------------------------------------------------
    // Write side
    //--------------------------------------------------------------------------
    localparam [2:0] W_IDLE    = 3'd0,
                     HAVE_ADDR = 3'd1,   // AW accepted, waiting for W
                     HAVE_DATA = 3'd2,   // W accepted, waiting for AW
                     W_WRITE   = 3'd3,   // write the bank, set BRESP
                     W_RESP    = 3'd4;   // BVALID = 1 until BREADY

    reg [2:0]  wstate;
    reg [31:0] awaddr_q;
    reg [31:0] wdata_q;
    reg [3:0]  wstrb_q;

    assign AWREADY = (wstate == W_IDLE) || (wstate == HAVE_DATA);
    assign WREADY  = (wstate == W_IDLE) || (wstate == HAVE_ADDR);
    assign BVALID  = (wstate == W_RESP);

    wire aw_hs = AWVALID & AWREADY;
    wire w_hs  = WVALID  & WREADY;

    wire       w_ok  = (awaddr_q[31:5] == 27'd0) && (awaddr_q[1:0] == 2'b00);
    wire [2:0] w_idx = awaddr_q[4:2];

    integer    i;
    reg [31:0] tmp;

    always @(posedge ACLK) begin
        if (!ARESETn) begin
            wstate   <= W_IDLE;
            BRESP    <= OKAY;
            awaddr_q <= 32'd0;
            wdata_q  <= 32'd0;
            wstrb_q  <= 4'd0;
            for (i = 0; i < 8; i = i + 1)
                bank[i] <= 32'd0;
        end else begin
            case (wstate)
                W_IDLE: begin
                    if (aw_hs) awaddr_q <= AWADDR;
                    if (w_hs) begin
                        wdata_q <= WDATA;
                        wstrb_q <= WSTRB;
                    end
                    if (aw_hs && w_hs) wstate <= W_WRITE;
                    else if (aw_hs)    wstate <= HAVE_ADDR;
                    else if (w_hs)     wstate <= HAVE_DATA;
                end

                HAVE_ADDR: begin
                    if (w_hs) begin
                        wdata_q <= WDATA;
                        wstrb_q <= WSTRB;
                        wstate  <= W_WRITE;
                    end
                end

                HAVE_DATA: begin
                    if (aw_hs) begin
                        awaddr_q <= AWADDR;
                        wstate   <= W_WRITE;
                    end
                end

                W_WRITE: begin
                    if (w_ok) begin
                        tmp = bank[w_idx];
                        for (i = 0; i < 4; i = i + 1)
                            if (wstrb_q[i]) tmp[8*i +: 8] = wdata_q[8*i +: 8];
                        bank[w_idx] <= tmp;
                        BRESP <= OKAY;
                    end else begin
                        BRESP <= SLVERR;
                    end
                    wstate <= W_RESP;
                end

                W_RESP: begin
                    if (BREADY) wstate <= W_IDLE;
                end

                default: wstate <= W_IDLE;
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Read side
    //--------------------------------------------------------------------------
    localparam R_IDLE  = 1'b0,
               R_VALID = 1'b1;          // RVALID = 1 until RREADY

    reg rstate;

    assign ARREADY = (rstate == R_IDLE);
    assign RVALID  = (rstate == R_VALID);

    wire ar_hs = ARVALID & ARREADY;
    wire r_ok  = (ARADDR[31:5] == 27'd0) && (ARADDR[1:0] == 2'b00);

    always @(posedge ACLK) begin
        if (!ARESETn) begin
            rstate <= R_IDLE;
            RDATA  <= 32'd0;
            RRESP  <= OKAY;
        end else begin
            case (rstate)
                R_IDLE: begin
                    if (ar_hs) begin
                        if (r_ok) begin
                            RDATA <= bank[ARADDR[4:2]];
                            RRESP <= OKAY;
                        end else begin
                            RDATA <= 32'd0;
                            RRESP <= SLVERR;
                        end
                        rstate <= R_VALID;
                    end
                end

                R_VALID: begin
                    if (RREADY) rstate <= R_IDLE;
                end
            endcase
        end
    end

endmodule
