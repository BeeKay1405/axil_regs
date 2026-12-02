`timescale 1ns / 1ps
//==============================================================================
// tb_slave.v  -  tests axil_slave_regs alone (the testbench plays the master)
//
//   - AW+W together / AW first / W first
//   - BREADY / RREADY already high, or delayed (stall)
//   - every WSTRB pattern (16)
//   - back-to-back writes
//   - SLVERR: 0x20, 0x12, 0x80000000, misaligned reads; 0x1C still OKAY
//   - reset in the middle of a transfer
//   - passive monitor: VALID/payload stable until READY, no early BVALID
//
// Convention: every task starts and ends 1 ns after a rising ACLK edge.
// Signals are sampled AT the edge, so they show the value the DUT sees.
// Prints "TB_SLAVE: ALL TESTS PASSED" at the end if nothing failed.
//==============================================================================
module tb_slave;

    reg         ACLK    = 1'b0;
    reg         ARESETn = 1'b0;

    reg  [31:0] AWADDR  = 32'd0;
    reg  [2:0]  AWPROT  = 3'b000;
    reg         AWVALID = 1'b0;
    wire        AWREADY;

    reg  [31:0] WDATA   = 32'd0;
    reg  [3:0]  WSTRB   = 4'd0;
    reg         WVALID  = 1'b0;
    wire        WREADY;

    wire [1:0]  BRESP;
    wire        BVALID;
    reg         BREADY  = 1'b0;

    reg  [31:0] ARADDR  = 32'd0;
    reg  [2:0]  ARPROT  = 3'b000;
    reg         ARVALID = 1'b0;
    wire        ARREADY;

    wire [31:0] RDATA;
    wire [1:0]  RRESP;
    wire        RVALID;
    reg         RREADY  = 1'b0;

    axil_slave_regs dut (
        .ACLK(ACLK),       .ARESETn(ARESETn),
        .AWADDR(AWADDR),   .AWPROT(AWPROT),   .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),     .WSTRB(WSTRB),     .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),     .BVALID(BVALID),   .BREADY(BREADY),
        .ARADDR(ARADDR),   .ARPROT(ARPROT),   .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),     .RRESP(RRESP),     .RVALID(RVALID),   .RREADY(RREADY),
        .dbg_sel(3'd0),    .dbg_data()          // debug port: tested in tb_bridge
    );

    always #5 ACLK = ~ACLK;                 // 100 MHz

    localparam [1:0] OKAY   = 2'b00;
    localparam [1:0] SLVERR = 2'b10;

    localparam [31:0] C0 = 32'h11223344;
    localparam [31:0] C1 = 32'h55667788;
    localparam [31:0] C2 = 32'h99AABBCC;
    localparam [31:0] C3 = 32'hDDEEFF00;

    integer errors = 0;

    task check(input [31:0] got, input [31:0] exp, input [8*24-1:0] what);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL  t=%0t  %0s: got %h, expected %h", $time, what, got, exp);
            end
        end
    endtask

    //--------------------------------------------------------------------------
    // Passive protocol monitor
    //--------------------------------------------------------------------------
    reg         bv_q, br_q, rv_q, rr_q;
    reg  [1:0]  bresp_q, rresp_q;
    reg  [31:0] rdata_q;
    reg  [31:0] aw_n, w_n, b_n;             // handshake counters

    always @(posedge ACLK) begin
        if (!ARESETn) begin
            bv_q <= 1'b0;  br_q <= 1'b0;  rv_q <= 1'b0;  rr_q <= 1'b0;
            aw_n <= 32'd0; w_n  <= 32'd0; b_n  <= 32'd0;
        end else begin
            // B: BVALID and BRESP stay stable until BREADY
            if (bv_q && !br_q) begin
                check(BVALID, 1,       "mon: BVALID dropped");
                check(BRESP,  bresp_q, "mon: BRESP changed");
            end
            // R: RVALID, RDATA, RRESP stay stable until RREADY
            if (rv_q && !rr_q) begin
                check(RVALID, 1,       "mon: RVALID dropped");
                check(RDATA,  rdata_q, "mon: RDATA changed");
                check(RRESP,  rresp_q, "mon: RRESP changed");
            end
            // BVALID only after both AW and W were accepted
            if (BVALID && !(b_n < aw_n && b_n < w_n)) begin
                errors = errors + 1;
                $display("FAIL  t=%0t  mon: BVALID before both AW and W accepted", $time);
            end
            if (AWVALID && AWREADY) aw_n <= aw_n + 1;
            if (WVALID  && WREADY)  w_n  <= w_n  + 1;
            if (BVALID  && BREADY)  b_n  <= b_n  + 1;

            bv_q <= BVALID;  br_q <= BREADY;  bresp_q <= BRESP;
            rv_q <= RVALID;  rr_q <= RREADY;  rresp_q <= RRESP;  rdata_q <= RDATA;
        end
    end

    //--------------------------------------------------------------------------
    // Master-side helper tasks
    //--------------------------------------------------------------------------
    task aw_phase(input [31:0] a);
        begin
            AWADDR  = a;
            AWVALID = 1'b1;
            @(posedge ACLK);
            while (!AWREADY) @(posedge ACLK);
            #1;
            AWVALID = 1'b0;
            AWADDR  = 32'hBAD0BAD0;         // garbage once the handshake is done
        end
    endtask

    task w_phase(input [31:0] d, input [3:0] s);
        begin
            WDATA  = d;
            WSTRB  = s;
            WVALID = 1'b1;
            @(posedge ACLK);
            while (!WREADY) @(posedge ACLK);
            #1;
            WVALID = 1'b0;
            WDATA  = 32'hBAD1BAD1;
            WSTRB  = 4'b0000;
        end
    endtask

    // dly < 0 : BREADY already high before BVALID
    // dly >= 0: BVALID is seen, then held waiting for dly extra cycles
    task b_phase(input integer dly, input [1:0] exp);
        integer k;
        begin
            if (dly < 0) begin
                BREADY = 1'b1;
                @(posedge ACLK);
                while (!BVALID) @(posedge ACLK);
                check(BRESP, exp, "BRESP");
                #1;
                BREADY = 1'b0;
            end else begin
                @(posedge ACLK);
                while (!BVALID) @(posedge ACLK);
                for (k = 0; k < dly; k = k + 1) @(posedge ACLK);
                #1;
                BREADY = 1'b1;
                @(posedge ACLK);            // handshake edge
                check(BVALID, 1,   "B handshake");
                check(BRESP,  exp, "BRESP");
                #1;
                BREADY = 1'b0;
            end
        end
    endtask

    // BVALID must stay low while we wait between AW and W
    task gap(input integer n);
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(posedge ACLK);
                check(BVALID, 0, "BVALID too early");
            end
            #1;
        end
    endtask

    // order: 0 = AW and W together, 1 = AW first, 2 = W first
    task wr(input integer order, input [31:0] a, input [31:0] d, input [3:0] s,
            input integer bdly, input [1:0] exp);
        begin
            case (order)
                0: begin
                    fork
                        aw_phase(a);
                        w_phase(d, s);
                    join
                end
                1: begin
                    aw_phase(a);
                    gap(3);
                    w_phase(d, s);
                end
                default: begin
                    w_phase(d, s);
                    gap(3);
                    aw_phase(a);
                end
            endcase
            b_phase(bdly, exp);
        end
    endtask

    // rdly < 0 : RREADY already high; rdly >= 0 : stall rdly extra cycles
    task rd(input [31:0] a, input integer rdly, input [31:0] exp_d, input [1:0] exp_r);
        integer k;
        begin
            if (rdly < 0) RREADY = 1'b1;
            ARADDR  = a;
            ARVALID = 1'b1;
            @(posedge ACLK);
            while (!ARREADY) @(posedge ACLK);
            #1;
            ARVALID = 1'b0;
            ARADDR  = 32'hBAD2BAD2;
            @(posedge ACLK);
            while (!RVALID) @(posedge ACLK);
            if (rdly >= 0) begin
                for (k = 0; k < rdly; k = k + 1) @(posedge ACLK);
                #1;
                RREADY = 1'b1;
                @(posedge ACLK);            // handshake edge
            end
            check(RVALID, 1,     "R handshake");
            check(RDATA,  exp_d, "RDATA");
            check(RRESP,  exp_r, "RRESP");
            #1;
            RREADY = 1'b0;
        end
    endtask

    task check_idle(input [8*24-1:0] what);
        begin
            check(AWREADY, 1, what);
            check(WREADY,  1, what);
            check(ARREADY, 1, what);
            check(BVALID,  0, what);
            check(RVALID,  0, what);
        end
    endtask

    //--------------------------------------------------------------------------
    // Test sequence
    //--------------------------------------------------------------------------
    initial begin : main
        integer    s, j;
        reg [31:0] merged, newd;

        repeat (4) @(posedge ACLK);
        #1 ARESETn = 1'b1;
        @(posedge ACLK);
        #1;

        $display("T1: idle outputs, registers cleared by reset");
        check_idle("idle after reset");
        rd(32'h00, 0, 32'd0, OKAY);
        rd(32'h1C, 0, 32'd0, OKAY);

        $display("T2: write A[0..3], all three AW/W orders, BREADY early/late");
        wr(0, 32'h00, C0, 4'hF, -1, OKAY);
        wr(1, 32'h04, C1, 4'hF,  0, OKAY);
        wr(2, 32'h08, C2, 4'hF,  1, OKAY);
        wr(0, 32'h0C, C3, 4'hF,  3, OKAY);
        rd(32'h00, -1, C0, OKAY);
        rd(32'h04,  0, C1, OKAY);
        rd(32'h08,  2, C2, OKAY);
        rd(32'h0C,  1, C3, OKAY);

        $display("T3: write B[0..3], read back");
        wr(2, 32'h10, C0, 4'hF, 0, OKAY);
        wr(1, 32'h14, C1, 4'hF, 2, OKAY);
        wr(0, 32'h18, C2, 4'hF, 0, OKAY);
        wr(2, 32'h1C, C3, 4'hF, 1, OKAY);
        rd(32'h10, 0, C0, OKAY);
        rd(32'h14, 0, C1, OKAY);
        rd(32'h18, 0, C2, OKAY);
        rd(32'h1C, 0, C3, OKAY);

        $display("T4: all 16 WSTRB patterns on B[0]");
        newd = 32'hAABBCCDD;
        for (s = 0; s < 16; s = s + 1) begin
            wr(0, 32'h10, C0, 4'hF, 0, OKAY);               // restore 11223344
            wr(s % 3, 32'h10, newd, s[3:0], s % 4, OKAY);   // partial write
            merged = C0;
            for (j = 0; j < 4; j = j + 1)
                if (s[j]) merged[8*j +: 8] = newd[8*j +: 8];
            rd(32'h10, (s % 3) - 1, merged, OKAY);
        end
        rd(32'h00, 0, C0, OKAY);                            // A[0] untouched
        rd(32'h14, 0, C1, OKAY);                            // B[1] untouched

        $display("T5: back-to-back writes (no idle cycles)");
        wr(0, 32'h14, 32'h01010101, 4'hF, -1, OKAY);
        wr(0, 32'h18, 32'h02020202, 4'hF, -1, OKAY);
        wr(0, 32'h1C, 32'h03030303, 4'hF, -1, OKAY);
        rd(32'h14, -1, 32'h01010101, OKAY);
        rd(32'h18, -1, 32'h02020202, OKAY);
        rd(32'h1C, -1, 32'h03030303, OKAY);

        $display("T6: address checks (SLVERR) and the 0x1C / 0x20 boundary");
        wr(0, 32'h1C, 32'h1C1C1C1C, 4'hF, 0, OKAY);
        rd(32'h1C, 0, 32'h1C1C1C1C, OKAY);
        wr(0, 32'h20,       32'h12345678, 4'hF, 1, SLVERR);
        wr(1, 32'h12,       32'h12345678, 4'hF, 0, SLVERR);
        wr(2, 32'h80000000, 32'h12345678, 4'hF, 0, SLVERR);
        rd(32'h00, 0, C0,           OKAY);                  // A[0] not overwritten by 0x20 / 0x80000000
        rd(32'h10, 0, 32'hAABBCCDD, OKAY);                  // B[0] not overwritten by 0x12
        rd(32'h20,       0, 32'd0, SLVERR);
        rd(32'h12,       1, 32'd0, SLVERR);
        rd(32'h13,      -1, 32'd0, SLVERR);
        rd(32'h80000000, 0, 32'd0, SLVERR);
        rd(32'h00, 0, C0, OKAY);                            // still fine afterwards

        $display("T7: reset in the middle of transfers");
        // (a) reset while the slave holds an address (HAVE_ADDR)
        aw_phase(32'h04);
        gap(2);
        ARESETn = 1'b0;
        repeat (2) @(posedge ACLK);
        #1 ARESETn = 1'b1;
        check_idle("idle after reset (a)");
        rd(32'h04, 0, 32'd0, OKAY);                         // bank cleared by reset
        rd(32'h10, 0, 32'd0, OKAY);
        wr(0, 32'h00, 32'hCAFEF00D, 4'hF, 0, OKAY);         // slave still alive
        rd(32'h00, 0, 32'hCAFEF00D, OKAY);

        // (b) reset while BVALID is waiting for BREADY (W_RESP)
        fork
            aw_phase(32'h08);
            w_phase(32'h0BADF00D, 4'hF);
        join
        @(posedge ACLK);
        while (!BVALID) @(posedge ACLK);
        #1 ARESETn = 1'b0;
        @(posedge ACLK);
        #1 check(BVALID, 0, "BVALID in reset (b)");
        @(posedge ACLK);
        #1 ARESETn = 1'b1;
        check_idle("idle after reset (b)");

        // (c) reset while RVALID is waiting for RREADY (R_VALID)
        ARADDR  = 32'h00;
        ARVALID = 1'b1;
        @(posedge ACLK);
        while (!ARREADY) @(posedge ACLK);
        #1 ARVALID = 1'b0;
        @(posedge ACLK);
        while (!RVALID) @(posedge ACLK);
        #1 ARESETn = 1'b0;
        @(posedge ACLK);
        #1 check(RVALID, 0, "RVALID in reset (c)");
        @(posedge ACLK);
        #1 ARESETn = 1'b1;
        check_idle("idle after reset (c)");
        wr(1, 32'h18, 32'h5A5A5A5A, 4'hF, 0, OKAY);        // and it keeps working
        rd(32'h18, 0, 32'h5A5A5A5A, OKAY);

        repeat (3) @(posedge ACLK);
        if (errors == 0) $display("TB_SLAVE: ALL TESTS PASSED");
        else             $display("TB_SLAVE: FAILED, %0d errors", errors);
        $finish;
    end

    // watchdog: a hung handshake would otherwise run forever
    initial begin
        #500000;
        $display("TB_SLAVE: TIMEOUT (a handshake never completed)");
        $finish;
    end

endmodule
