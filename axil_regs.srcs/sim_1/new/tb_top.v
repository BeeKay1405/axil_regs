`timescale 1ns / 1ps
//==============================================================================
// tb_top.v  -  the whole tree: test_sequencer + axil_master + axil_slave_regs
//
//   Run 1  after power-up reset          -> expect pass, err_count 0
//   Run 2  after a reset in between      -> expect pass (registers were cleared)
//   Run 3  without reset, B holds old data -> expect pass (step 2 clears B)
//   Run 4  fault injection: B[1] is corrupted before step 4 -> expect fail
//   Run 5  clean run again               -> expect pass (pass/fail/err_count restart)
//
// VIO and ILA are not simulated here; start_test plays the VIO start button.
// Prints "TB_TOP: ALL TESTS PASSED" at the end if nothing failed.
//==============================================================================
module tb_top;

    reg         ACLK       = 1'b0;
    reg         ARESETn    = 1'b0;
    reg         start_test = 1'b0;

    wire        busy, test_done, pass, fail;
    wire [7:0]  err_count;
    wire [2:0]  step;

    // sequencer <-> master
    wire        start, cmd_wr, done;
    wire [31:0] cmd_addr, cmd_wdata, rd_data;
    wire [3:0]  cmd_wstrb;
    wire [1:0]  cmd_order, resp;

    // AXI4-Lite bus
    wire [31:0] AWADDR, WDATA, ARADDR, RDATA;
    wire [2:0]  AWPROT, ARPROT;
    wire [3:0]  WSTRB;
    wire [1:0]  BRESP, RRESP;
    wire        AWVALID, AWREADY, WVALID, WREADY, BVALID, BREADY;
    wire        ARVALID, ARREADY, RVALID, RREADY;

    test_sequencer u_seq (
        .ACLK(ACLK), .ARESETn(ARESETn),
        .start_test(start_test),
        .busy(busy), .test_done(test_done), .pass(pass), .fail(fail),
        .err_count(err_count), .step(step),
        .start(start), .cmd_wr(cmd_wr), .cmd_addr(cmd_addr), .cmd_wdata(cmd_wdata),
        .cmd_wstrb(cmd_wstrb), .cmd_order(cmd_order),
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
        .dbg_sel(3'd0),    .dbg_data()          // debug port: tested in tb_bridge
    );

    always #5 ACLK = ~ACLK;

    integer errors = 0;

    task check(input [31:0] got, input [31:0] exp, input [8*24-1:0] what);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL  t=%0t  %0s: got %h, expected %h", $time, what, got, exp);
            end
        end
    endtask

    // press "start" and wait until the sequencer says test_done
    task run_test;
        begin
            #1 start_test = 1'b1;
            @(posedge ACLK);
            #1 start_test = 1'b0;
            @(posedge ACLK);
            while (!test_done) @(posedge ACLK);
            #1;
        end
    endtask

    task do_reset;
        begin
            #1 ARESETn = 1'b0;
            repeat (3) @(posedge ACLK);
            #1 ARESETn = 1'b1;
            @(posedge ACLK);
            #1;
        end
    endtask

    task expect_pass(input [8*24-1:0] what);
        begin
            check(pass,      1, what);
            check(fail,      0, what);
            check(err_count, 0, what);
            check(busy,      0, what);
        end
    endtask

    // register contents left behind by a clean run
    task check_final_registers;
        begin
            check(u_slave.bank[0], 32'h11223344, "A[0]");
            check(u_slave.bank[1], 32'h55667788, "A[1]");
            check(u_slave.bank[2], 32'h99AABBCC, "A[2]");
            check(u_slave.bank[3], 32'hDDEEFF00, "A[3]");
            check(u_slave.bank[4], 32'h11EE33EE, "B[0] (step 5)");
            check(u_slave.bank[5], 32'h55667788, "B[1]");
            check(u_slave.bank[6], 32'h99AABBCC, "B[2]");
            check(u_slave.bank[7], 32'h1C1C1C1C, "B[3] (step 6)");
        end
    endtask

    initial begin : main
        repeat (4) @(posedge ACLK);
        #1 ARESETn = 1'b1;
        @(posedge ACLK);
        #1;
        check(pass, 0, "idle: pass");
        check(fail, 0, "idle: fail");
        check(busy, 0, "idle: busy");

        $display("Run 1: after power-up reset");
        run_test;
        expect_pass("run 1");
        check_final_registers;
        $display("        pass=%b fail=%b err_count=%0d", pass, fail, err_count);

        $display("Run 2: reset in between");
        do_reset;
        check(pass, 0, "pass cleared by reset");
        run_test;
        expect_pass("run 2");
        check_final_registers;

        $display("Run 3: no reset, B already holds old data");
        run_test;
        expect_pass("run 3");
        check_final_registers;

        $display("Run 4: fault injection (B[1] corrupted before step 4)");
        #1 start_test = 1'b1;
        @(posedge ACLK);
        #1 start_test = 1'b0;
        @(posedge ACLK);
        while (u_seq.pc != 5'd20) @(posedge ACLK);
        #1 u_slave.bank[5] = 32'hDEADBEEF;
        while (!test_done) @(posedge ACLK);
        #1;
        check(pass,      0, "run 4: pass must be 0");
        check(fail,      1, "run 4: fail must be 1");
        check(err_count, 1, "run 4: err_count");
        $display("        pass=%b fail=%b err_count=%0d (expected 0 1 1)", pass, fail, err_count);

        $display("Run 5: clean run after a failed one");
        run_test;
        expect_pass("run 5");
        check_final_registers;

        repeat (3) @(posedge ACLK);
        if (errors == 0) $display("TB_TOP: ALL TESTS PASSED");
        else             $display("TB_TOP: FAILED, %0d errors", errors);
        $finish;
    end

    // watchdog
    initial begin
        #2000000;
        $display("TB_TOP: TIMEOUT (test never finished)");
        $finish;
    end

endmodule
