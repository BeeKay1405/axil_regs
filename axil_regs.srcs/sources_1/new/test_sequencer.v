`timescale 1ns / 1ps
//==============================================================================
// test_sequencer.v  -  decides WHAT to do; knows nothing about AXI
//
// It sends one command at a time to axil_master, waits for done, and checks
// the response code and (for reads) the data against constants written here.
// Every read is compared with a constant, never with a value read earlier,
// so a broken read path cannot fake a PASS.
//
//   Step 1  write A[0..3] = 11223344 55667788 99AABBCC DDEEFF00   (AW/W orders vary)
//   Step 2  write 0 to B[0..3], read B back, expect 0
//   Step 3  copy A -> B : read A[i], check it, write that value to B[i]
//   Step 4  read B[0..3], compare with the constants
//   Step 5  write EEEEEEEE to B[0], WSTRB = 0101, W before AW -> expect 11EE33EE
//   Step 6  boundary: write 1C1C1C1C to 0x1C -> OKAY, read it back;
//           write 0x20 -> SLVERR, A[0] unchanged, read 0x20 -> SLVERR
//
// start_test : rising edge starts a run (from VIO). A run can be started again
//              after test_done. pass / fail / err_count are valid when test_done = 1.
//==============================================================================
module test_sequencer (
    input  wire        ACLK,
    input  wire        ARESETn,

    // from VIO (or the testbench)
    input  wire        start_test,

    // to VIO / LEDs / ILA
    output wire        busy,
    output reg         test_done,
    output reg         pass,
    output reg         fail,
    output reg  [7:0]  err_count,
    output reg  [2:0]  step,

    // command interface to axil_master
    output wire        start,
    output wire        cmd_wr,
    output wire [31:0] cmd_addr,
    output wire [31:0] cmd_wdata,
    output wire [3:0]  cmd_wstrb,
    output wire [1:0]  cmd_order,
    input  wire        done,
    input  wire [31:0] rd_data,
    input  wire [1:0]  resp
);

    localparam [1:0] OKAY   = 2'b00;
    localparam [1:0] SLVERR = 2'b10;

    // expected constants
    localparam [31:0] C0 = 32'h11223344;
    localparam [31:0] C1 = 32'h55667788;
    localparam [31:0] C2 = 32'h99AABBCC;
    localparam [31:0] C3 = 32'hDDEEFF00;

    localparam [4:0] LAST = 5'd30;          // 31 commands, 0..30

    //--------------------------------------------------------------------------
    // Command table: what command number "pc" does
    //--------------------------------------------------------------------------
    reg        rom_wr;
    reg [31:0] rom_addr;
    reg [31:0] rom_wdata;
    reg [3:0]  rom_wstrb;
    reg [1:0]  rom_order;
    reg        rom_copy;         // write data = value read by the previous command
    reg [1:0]  rom_exp_resp;
    reg        rom_chk;          // compare rd_data with rom_exp_data
    reg [31:0] rom_exp_data;
    reg [4:0]  pc;

    always @* begin
        rom_wr       = 1'b1;
        rom_addr     = 32'h00;
        rom_wdata    = 32'd0;
        rom_wstrb    = 4'hF;
        rom_order    = 2'b00;
        rom_copy     = 1'b0;
        rom_exp_resp = OKAY;
        rom_chk      = 1'b0;
        rom_exp_data = 32'd0;
        case (pc)
            // Step 1: write A
            5'd0:  begin rom_addr = 32'h00; rom_wdata = C0; rom_order = 2'b00; end
            5'd1:  begin rom_addr = 32'h04; rom_wdata = C1; rom_order = 2'b01; end
            5'd2:  begin rom_addr = 32'h08; rom_wdata = C2; rom_order = 2'b10; end
            5'd3:  begin rom_addr = 32'h0C; rom_wdata = C3; rom_order = 2'b00; end

            // Step 2: clear B, read it back as 0
            5'd4:  begin rom_addr = 32'h10; rom_wdata = 32'd0; end
            5'd5:  begin rom_addr = 32'h14; rom_wdata = 32'd0; end
            5'd6:  begin rom_addr = 32'h18; rom_wdata = 32'd0; end
            5'd7:  begin rom_addr = 32'h1C; rom_wdata = 32'd0; end
            5'd8:  begin rom_wr = 1'b0; rom_addr = 32'h10; rom_chk = 1'b1; rom_exp_data = 32'd0; end
            5'd9:  begin rom_wr = 1'b0; rom_addr = 32'h14; rom_chk = 1'b1; rom_exp_data = 32'd0; end
            5'd10: begin rom_wr = 1'b0; rom_addr = 32'h18; rom_chk = 1'b1; rom_exp_data = 32'd0; end
            5'd11: begin rom_wr = 1'b0; rom_addr = 32'h1C; rom_chk = 1'b1; rom_exp_data = 32'd0; end

            // Step 3: copy A -> B (read A[i], check it, write it to B[i])
            5'd12: begin rom_wr = 1'b0; rom_addr = 32'h00; rom_chk = 1'b1; rom_exp_data = C0; end
            5'd13: begin rom_addr = 32'h10; rom_copy = 1'b1; end
            5'd14: begin rom_wr = 1'b0; rom_addr = 32'h04; rom_chk = 1'b1; rom_exp_data = C1; end
            5'd15: begin rom_addr = 32'h14; rom_copy = 1'b1; end
            5'd16: begin rom_wr = 1'b0; rom_addr = 32'h08; rom_chk = 1'b1; rom_exp_data = C2; end
            5'd17: begin rom_addr = 32'h18; rom_copy = 1'b1; end
            5'd18: begin rom_wr = 1'b0; rom_addr = 32'h0C; rom_chk = 1'b1; rom_exp_data = C3; end
            5'd19: begin rom_addr = 32'h1C; rom_copy = 1'b1; end

            // Step 4: read B, compare with the constants
            5'd20: begin rom_wr = 1'b0; rom_addr = 32'h10; rom_chk = 1'b1; rom_exp_data = C0; end
            5'd21: begin rom_wr = 1'b0; rom_addr = 32'h14; rom_chk = 1'b1; rom_exp_data = C1; end
            5'd22: begin rom_wr = 1'b0; rom_addr = 32'h18; rom_chk = 1'b1; rom_exp_data = C2; end
            5'd23: begin rom_wr = 1'b0; rom_addr = 32'h1C; rom_chk = 1'b1; rom_exp_data = C3; end

            // Step 5: partial write, data before address
            5'd24: begin rom_addr = 32'h10; rom_wdata = 32'hEEEEEEEE;
                         rom_wstrb = 4'b0101; rom_order = 2'b10; end
            5'd25: begin rom_wr = 1'b0; rom_addr = 32'h10; rom_chk = 1'b1;
                         rom_exp_data = 32'h11EE33EE; end

            // Step 6: address boundary 0x1C / 0x20
            5'd26: begin rom_addr = 32'h1C; rom_wdata = 32'h1C1C1C1C; end
            5'd27: begin rom_wr = 1'b0; rom_addr = 32'h1C; rom_chk = 1'b1;
                         rom_exp_data = 32'h1C1C1C1C; end
            5'd28: begin rom_addr = 32'h20; rom_wdata = 32'h20202020; rom_exp_resp = SLVERR; end
            5'd29: begin rom_wr = 1'b0; rom_addr = 32'h00; rom_chk = 1'b1; rom_exp_data = C0; end
            5'd30: begin rom_wr = 1'b0; rom_addr = 32'h20; rom_exp_resp = SLVERR;
                         rom_chk = 1'b1; rom_exp_data = 32'd0; end

            default: ;
        endcase
    end

    //--------------------------------------------------------------------------
    // Sequencer FSM
    //--------------------------------------------------------------------------
    localparam [2:0] S_IDLE  = 3'd0,
                     S_ISSUE = 3'd1,   // start = 1 for one cycle
                     S_WAIT  = 3'd2,   // wait for the master's done
                     S_CHECK = 3'd3,   // compare, then next command or finish
                     S_END   = 3'd4;   // test_done = 1, pass / fail valid

    reg [2:0]  state;
    reg        start_q;
    reg [1:0]  resp_q;
    reg [31:0] rd_q;
    reg [31:0] copy_q;                 // last value read, used by the copy writes

    assign busy = (state == S_ISSUE) || (state == S_WAIT) || (state == S_CHECK);

    assign start     = (state == S_ISSUE);
    assign cmd_wr    = rom_wr;
    assign cmd_addr  = rom_addr;
    assign cmd_wdata = rom_copy ? copy_q : rom_wdata;
    assign cmd_wstrb = rom_wstrb;
    assign cmd_order = rom_order;

    wire start_rise = start_test & ~start_q;
    wire bad        = (resp_q != rom_exp_resp) | (rom_chk & (rd_q != rom_exp_data));

    // which of the 6 steps is running (for the ILA and the VIO)
    always @* begin
        if      (pc <= 5'd3)  step = 3'd1;
        else if (pc <= 5'd11) step = 3'd2;
        else if (pc <= 5'd19) step = 3'd3;
        else if (pc <= 5'd23) step = 3'd4;
        else if (pc <= 5'd25) step = 3'd5;
        else                  step = 3'd6;
    end

    always @(posedge ACLK) begin
        if (!ARESETn) begin
            state     <= S_IDLE;
            start_q   <= 1'b0;
            pc        <= 5'd0;
            err_count <= 8'd0;
            test_done <= 1'b0;
            pass      <= 1'b0;
            fail      <= 1'b0;
            resp_q    <= 2'b00;
            rd_q      <= 32'd0;
            copy_q    <= 32'd0;
        end else begin
            start_q <= start_test;
            case (state)
                S_IDLE, S_END: begin
                    if (start_rise) begin
                        pc        <= 5'd0;
                        err_count <= 8'd0;
                        test_done <= 1'b0;
                        pass      <= 1'b0;
                        fail      <= 1'b0;
                        state     <= S_ISSUE;
                    end
                end

                S_ISSUE: state <= S_WAIT;

                S_WAIT: begin
                    if (done) begin
                        resp_q <= resp;
                        rd_q   <= rd_data;
                        state  <= S_CHECK;
                    end
                end

                S_CHECK: begin
                    if (bad && err_count != 8'hFF) err_count <= err_count + 8'd1;
                    if (!rom_wr) copy_q <= rd_q;
                    if (pc == LAST) begin
                        test_done <= 1'b1;
                        pass      <= ~(bad | (err_count != 8'd0));
                        fail      <=   bad | (err_count != 8'd0);
                        state     <= S_END;
                    end else begin
                        pc    <= pc + 5'd1;
                        state <= S_ISSUE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
