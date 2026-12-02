`timescale 1ns / 1ps
//==============================================================================
// tb_master.v  -  tests axil_master alone (the testbench plays the slave)
//
// The responder below is a configurable slave model:
//   aw_wait, w_wait, ar_wait   cycles before AWREADY / WREADY / ARREADY
//   b_delay, r_delay           cycles before BVALID / RVALID
//   aw_need_w                  AWREADY only after WVALID was seen
//   w_need_aw                  WREADY  only after AWVALID was seen
//   bresp_cfg, rresp_cfg       response the responder sends
// A master that waits for AWREADY before raising WVALID (or the reverse)
// hangs against aw_need_w / w_need_aw, and the watchdog reports a TIMEOUT.
//
// Read data returned by the responder = { ARADDR[15:0], 16'hBEEF }.
// Prints "TB_MASTER: ALL TESTS PASSED" at the end if nothing failed.
//==============================================================================
module tb_master;

    reg         ACLK    = 1'b0;
    reg         ARESETn = 1'b0;

    // command side
    reg         start     = 1'b0;
    reg         cmd_wr    = 1'b0;
    reg  [31:0] cmd_addr  = 32'd0;
    reg  [31:0] cmd_wdata = 32'd0;
    reg  [3:0]  cmd_wstrb = 4'd0;
    reg  [1:0]  cmd_order = 2'd0;
    wire        done;
    wire [31:0] rd_data;
    wire [1:0]  resp;

    // AXI side
    wire [31:0] AWADDR;
    wire [2:0]  AWPROT;
    wire        AWVALID;
    reg         AWREADY = 1'b0;
    wire [31:0] WDATA;
    wire [3:0]  WSTRB;
    wire        WVALID;
    reg         WREADY  = 1'b0;
    reg  [1:0]  BRESP   = 2'b00;
    reg         BVALID  = 1'b0;
    wire        BREADY;
    wire [31:0] ARADDR;
    wire [2:0]  ARPROT;
    wire        ARVALID;
    reg         ARREADY = 1'b0;
    reg  [31:0] RDATA   = 32'd0;
    reg  [1:0]  RRESP   = 2'b00;
    reg         RVALID  = 1'b0;
    wire        RREADY;

    axil_master dut (
        .ACLK(ACLK),         .ARESETn(ARESETn),
        .start(start),       .cmd_wr(cmd_wr),       .cmd_addr(cmd_addr),
        .cmd_wdata(cmd_wdata), .cmd_wstrb(cmd_wstrb), .cmd_order(cmd_order),
        .done(done),         .rd_data(rd_data),     .resp(resp),
        .AWADDR(AWADDR),     .AWPROT(AWPROT),       .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),       .WSTRB(WSTRB),         .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),       .BVALID(BVALID),       .BREADY(BREADY),
        .ARADDR(ARADDR),     .ARPROT(ARPROT),       .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),       .RRESP(RRESP),         .RVALID(RVALID),   .RREADY(RREADY)
    );

    always #5 ACLK = ~ACLK;

    localparam [1:0] OKAY   = 2'b00;
    localparam [1:0] SLVERR = 2'b10;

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
    // Responder (slave model)
    //--------------------------------------------------------------------------
    integer aw_wait = 0, w_wait = 0, ar_wait = 0, b_delay = 0, r_delay = 0;
    reg     aw_need_w = 1'b0, w_need_aw = 1'b0;
    reg [1:0] bresp_cfg = OKAY, rresp_cfg = OKAY;

    integer aw_cnt = 0, w_cnt = 0, b_cnt = 0, ar_cnt = 0, r_cnt = 0;
    reg         aw_got = 1'b0, w_got = 1'b0, ar_got = 1'b0;
    reg  [31:0] got_awaddr = 32'd0, got_wdata = 32'd0, got_araddr = 32'd0;
    reg  [3:0]  got_wstrb  = 4'd0;

    // AW: READY is a one-cycle pulse
    always @(posedge ACLK) begin
        if (!ARESETn) begin
            AWREADY <= 1'b0;  aw_cnt <= 0;  aw_got <= 1'b0;
        end else begin
            AWREADY <= 1'b0;
            if (AWVALID && AWREADY) begin
                aw_got <= 1'b1;  got_awaddr <= AWADDR;  aw_cnt <= 0;
            end else if (AWVALID && !AWREADY && !aw_got) begin
                if (aw_cnt >= aw_wait && (!aw_need_w || WVALID || w_got)) AWREADY <= 1'b1;
                else aw_cnt <= aw_cnt + 1;
            end
            if (BVALID && BREADY) aw_got <= 1'b0;
        end
    end

    // W
    always @(posedge ACLK) begin
        if (!ARESETn) begin
            WREADY <= 1'b0;  w_cnt <= 0;  w_got <= 1'b0;
        end else begin
            WREADY <= 1'b0;
            if (WVALID && WREADY) begin
                w_got <= 1'b1;  got_wdata <= WDATA;  got_wstrb <= WSTRB;  w_cnt <= 0;
            end else if (WVALID && !WREADY && !w_got) begin
                if (w_cnt >= w_wait && (!w_need_aw || AWVALID || aw_got)) WREADY <= 1'b1;
                else w_cnt <= w_cnt + 1;
            end
            if (BVALID && BREADY) w_got <= 1'b0;
        end
    end

    // B: after both AW and W were accepted
    always @(posedge ACLK) begin
        if (!ARESETn) begin
            BVALID <= 1'b0;  b_cnt <= 0;
        end else if (BVALID) begin
            if (BREADY) BVALID <= 1'b0;
        end else if (aw_got && w_got) begin
            if (b_cnt >= b_delay) begin
                BVALID <= 1'b1;  BRESP <= bresp_cfg;  b_cnt <= 0;
            end else b_cnt <= b_cnt + 1;
        end
    end

    // AR and R
    always @(posedge ACLK) begin
        if (!ARESETn) begin
            ARREADY <= 1'b0;  RVALID <= 1'b0;  ar_cnt <= 0;  r_cnt <= 0;  ar_got <= 1'b0;
        end else begin
            ARREADY <= 1'b0;
            if (RVALID) begin
                if (RREADY) RVALID <= 1'b0;
            end else if (ARVALID && ARREADY) begin
                ar_got <= 1'b1;  got_araddr <= ARADDR;  r_cnt <= 0;  ar_cnt <= 0;
            end else if (ar_got) begin
                if (r_cnt >= r_delay) begin
                    RVALID <= 1'b1;
                    RDATA  <= {got_araddr[15:0], 16'hBEEF};
                    RRESP  <= rresp_cfg;
                    ar_got <= 1'b0;
                end else r_cnt <= r_cnt + 1;
            end else if (ARVALID && !ARREADY) begin
                if (ar_cnt >= ar_wait) ARREADY <= 1'b1;
                else ar_cnt <= ar_cnt + 1;
            end
        end
    end

    //--------------------------------------------------------------------------
    // Passive monitor of the master's behaviour
    //--------------------------------------------------------------------------
    reg         awv_q, wv_q, arv_q, awr_q, wr_q, arr_q, done_q;
    reg  [31:0] awaddr_q, wdata_q, araddr_q;
    reg  [3:0]  wstrb_q;
    reg  [31:0] cyc = 32'd0;
    reg         awv_seen = 1'b0, wv_seen = 1'b0;
    reg  [31:0] awv_cyc = 32'd0, wv_cyc = 32'd0;

    always @(posedge ACLK) begin
        cyc <= cyc + 1;
        if (!ARESETn) begin
            awv_q <= 1'b0; wv_q <= 1'b0; arv_q <= 1'b0;
            awr_q <= 1'b0; wr_q <= 1'b0; arr_q <= 1'b0; done_q <= 1'b0;
        end else begin
            // VALID and payload stay stable until READY
            if (awv_q && !awr_q) begin
                check(AWVALID, 1,        "mon: AWVALID dropped");
                check(AWADDR,  awaddr_q, "mon: AWADDR changed");
            end
            if (wv_q && !wr_q) begin
                check(WVALID, 1,       "mon: WVALID dropped");
                check(WDATA,  wdata_q, "mon: WDATA changed");
                check(WSTRB,  wstrb_q, "mon: WSTRB changed");
            end
            if (arv_q && !arr_q) begin
                check(ARVALID, 1,        "mon: ARVALID dropped");
                check(ARADDR,  araddr_q, "mon: ARADDR changed");
            end
            // done lasts exactly one cycle
            if (done_q && done) check(0, 1, "mon: done longer than 1 cycle");
            // no VALID together with done, no read and write at the same time
            if (done && (AWVALID | WVALID | ARVALID)) check(0, 1, "mon: VALID while done");
            if ((AWVALID | WVALID) && ARVALID)        check(0, 1, "mon: read and write together");
            check(AWPROT, 0, "mon: AWPROT");
            check(ARPROT, 0, "mon: ARPROT");

            // first cycle each VALID is seen (used for the order check)
            if (AWVALID && !awv_seen) begin awv_seen <= 1'b1; awv_cyc <= cyc; end
            if (WVALID  && !wv_seen)  begin wv_seen  <= 1'b1; wv_cyc  <= cyc; end

            awv_q <= AWVALID;  awr_q <= AWREADY;  awaddr_q <= AWADDR;
            wv_q  <= WVALID;   wr_q  <= WREADY;   wdata_q  <= WDATA;  wstrb_q <= WSTRB;
            arv_q <= ARVALID;  arr_q <= ARREADY;  araddr_q <= ARADDR;
            done_q <= done;
        end
    end

    //--------------------------------------------------------------------------
    // Command driver. Tasks start 1 ns after a clock edge.
    // issue() returns AT the edge where done is seen (not +1).
    //--------------------------------------------------------------------------
    task issue(input wr, input [31:0] a, input [31:0] d, input [3:0] s, input [1:0] ord);
        begin
            awv_seen = 1'b0;
            wv_seen  = 1'b0;
            cmd_wr = wr;  cmd_addr = a;  cmd_wdata = d;  cmd_wstrb = s;  cmd_order = ord;
            start = 1'b1;
            @(posedge ACLK);
            #1;
            start     = 1'b0;
            cmd_addr  = 32'hBAD0BAD0;          // garbage: the master must have latched the command
            cmd_wdata = 32'hBAD1BAD1;
            cmd_wstrb = 4'b0000;
            cmd_order = 2'b11;
            cmd_wr    = ~wr;
            @(posedge ACLK);
            while (!done) @(posedge ACLK);
        end
    endtask

    task do_write(input [1:0] ord, input [31:0] a, input [31:0] d, input [3:0] s,
                  input [1:0] exp_resp);
        begin
            issue(1'b1, a, d, s, ord);
            check(resp,       exp_resp, "write resp");
            check(got_awaddr, a,        "AWADDR at slave");
            check(got_wdata,  d,        "WDATA at slave");
            check(got_wstrb,  s,        "WSTRB at slave");
            if      (ord == 2'b01) check(wv_cyc,  awv_cyc + 1, "AW first (W 1 cycle later)");
            else if (ord == 2'b10) check(awv_cyc, wv_cyc + 1,  "W first (AW 1 cycle later)");
            else                   check(awv_cyc, wv_cyc,      "AW and W together");
            #1;
        end
    endtask

    task do_read(input [31:0] a, input [1:0] exp_resp);
        begin
            issue(1'b0, a, 32'd0, 4'd0, 2'b00);
            check(resp,       exp_resp,              "read resp");
            check(got_araddr, a,                     "ARADDR at slave");
            check(rd_data,    {a[15:0], 16'hBEEF},   "rd_data");
            #1;
        end
    endtask

    task all_valids_low(input [8*24-1:0] what);
        begin
            check(AWVALID, 0, what);
            check(WVALID,  0, what);
            check(ARVALID, 0, what);
        end
    endtask

    //--------------------------------------------------------------------------
    // Test sequence
    //--------------------------------------------------------------------------
    integer o;

    initial begin : main
        repeat (4) @(posedge ACLK);
        #1;
        all_valids_low("VALIDs low in reset");
        ARESETn = 1'b1;
        @(posedge ACLK);
        #1;
        all_valids_low("VALIDs low in IDLE");

        $display("T1: writes, no stalls, three orders");
        do_write(2'b00, 32'h00, 32'h11223344, 4'hF, OKAY);
        do_write(2'b01, 32'h04, 32'h55667788, 4'hF, OKAY);
        do_write(2'b10, 32'h10, 32'hEEEEEEEE, 4'b0101, OKAY);

        $display("T2: writes with READY stalls and a delayed response");
        aw_wait = 3;  w_wait = 0;  b_delay = 0;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h08, 32'h99AABBCC, 4'hF, OKAY);
        aw_wait = 0;  w_wait = 4;  b_delay = 3;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h0C, 32'hDDEEFF00, 4'hF, OKAY);
        aw_wait = 5;  w_wait = 2;  b_delay = 6;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h14, 32'h0000A5A5, 4'b0011, OKAY);
        aw_wait = 0;  w_wait = 0;  b_delay = 0;

        $display("T3: AWREADY only after WVALID / WREADY only after AWVALID (master must not wait)");
        aw_need_w = 1'b1;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h18, 32'h01234567, 4'hF, OKAY);
        aw_need_w = 1'b0;  w_need_aw = 1'b1;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h1C, 32'h89ABCDEF, 4'hF, OKAY);
        aw_need_w = 1'b1;  w_need_aw = 1'b1;
        for (o = 0; o < 3; o = o + 1) do_write(o, 32'h1C, 32'hCAFEBABE, 4'hF, OKAY);
        aw_need_w = 1'b0;  w_need_aw = 1'b0;

        $display("T4: SLVERR from the slave is reported in resp");
        bresp_cfg = SLVERR;
        do_write(2'b00, 32'h20, 32'h12345678, 4'hF, SLVERR);
        bresp_cfg = OKAY;
        do_write(2'b00, 32'h00, 32'h11223344, 4'hF, OKAY);

        $display("T5: reads, with and without stalls");
        do_read(32'h00, OKAY);
        do_read(32'h10, OKAY);
        ar_wait = 3;  r_delay = 0;
        do_read(32'h14, OKAY);
        ar_wait = 0;  r_delay = 4;
        do_read(32'h18, OKAY);
        ar_wait = 2;  r_delay = 3;
        do_read(32'h1C, OKAY);
        rresp_cfg = SLVERR;
        do_read(32'h20, SLVERR);
        rresp_cfg = OKAY;
        ar_wait = 0;  r_delay = 0;

        $display("T6: back-to-back commands (start right after done)");
        do_write(2'b00, 32'h04, 32'h0A0A0A0A, 4'hF, OKAY);
        do_read (32'h04, OKAY);
        do_write(2'b10, 32'h08, 32'h0B0B0B0B, 4'hF, OKAY);
        do_write(2'b01, 32'h0C, 32'h0C0C0C0C, 4'hF, OKAY);
        do_read (32'h0C, OKAY);

        $display("T7: reset in the middle of a transfer");
        // (a) write stuck because AWREADY never comes
        aw_wait = 1000;
        cmd_wr = 1'b1;  cmd_addr = 32'h04;  cmd_wdata = 32'h12121212;  cmd_wstrb = 4'hF;
        cmd_order = 2'b00;  start = 1'b1;
        @(posedge ACLK);
        #1 start = 1'b0;
        repeat (4) @(posedge ACLK);
        #1 check(AWVALID, 1, "AWVALID held while stalled");
        ARESETn = 1'b0;
        @(posedge ACLK);
        #1 all_valids_low("VALIDs low after reset");
        check(BREADY, 0, "BREADY low in reset");
        check(RREADY, 0, "RREADY low in reset");
        @(posedge ACLK);
        #1 ARESETn = 1'b1;
        aw_wait = 0;
        do_write(2'b00, 32'h04, 32'h5A5A5A5A, 4'hF, OKAY);      // still works

        // (b) read stuck waiting for RVALID
        r_delay = 1000;
        cmd_wr = 1'b0;  cmd_addr = 32'h08;  start = 1'b1;
        @(posedge ACLK);
        #1 start = 1'b0;
        repeat (6) @(posedge ACLK);
        #1 check(RREADY, 1, "RREADY high while waiting");
        ARESETn = 1'b0;
        @(posedge ACLK);
        #1 all_valids_low("VALIDs low after reset (b)");
        check(RREADY, 0, "RREADY low in reset (b)");
        @(posedge ACLK);
        #1 ARESETn = 1'b1;
        r_delay = 0;
        do_read(32'h08, OKAY);

        repeat (3) @(posedge ACLK);
        if (errors == 0) $display("TB_MASTER: ALL TESTS PASSED");
        else             $display("TB_MASTER: FAILED, %0d errors", errors);
        $finish;
    end

    // watchdog: a master that waits for READY before raising VALID ends up here
    initial begin
        #500000;
        $display("TB_MASTER: TIMEOUT (a handshake never completed)");
        $finish;
    end

endmodule
