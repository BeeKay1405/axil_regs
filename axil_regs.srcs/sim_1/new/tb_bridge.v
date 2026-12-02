`timescale 1ns / 1ps
//==============================================================================
// tb_bridge.v  -  tests the PC side: UART bytes -> cmd_bridge -> master -> slave
//                 and back, using axil_core exactly as top.v uses it.
//
// The testbench plays the PC: it bit-bangs UART packets into uart_rx_pin and
// captures every byte that comes out on uart_tx_pin (a monitor stores them in
// a queue, so no reply byte can be missed). CLKS_PER_BIT = 8 keeps it fast.
//
// What it checks
//   T1  write then read back, all 8 registers, distinct values (checks the
//       slave through the AXI read AND through the dbg_data debug port)
//   T2  all three AW/W orders through the bridge
//   T3  partial write with WSTRB = 0101 -> 11EE33EE, all 16 strobe patterns
//   T4  bad addresses 0x20, 0x12, 0x80000000: resp = SLVERR, nothing written
//   T5  status request, self-test started from the PC, polled until done,
//       final register contents checked, bridge usable afterwards
//   T6  self-test started from the VIO (start_test) while a PC command arrives:
//       the PC command is rejected (resp = 3) and the self-test still passes
//   T7  junk bytes and a half packet: the link resynchronises
//   T8  reset in the middle of a packet; everything works again afterwards
//   T9  seg7 decoder: all 16 hex digits, one digit enabled at a time
//==============================================================================
module tb_bridge;

    localparam integer CPB = 8;                 // clocks per UART bit in this test

    reg clk = 1'b0;
    always #5 clk = ~clk;                       // 100 MHz

    reg        ARESETn    = 1'b0;
    reg        start_test = 1'b0;
    reg        rx         = 1'b1;
    reg  [2:0] dbg_sel    = 3'd0;

    wire        tx;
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

    axil_core #(.CLKS_PER_BIT(CPB), .TMO_CLKS(2000)) dut (
        .ACLK(clk), .ARESETn(ARESETn),
        .start_test(start_test),
        .busy(busy), .test_done(test_done), .pass(pass), .fail(fail),
        .err_count(err_count), .step(step),
        .uart_rx_pin(rx), .uart_tx_pin(tx),
        .dbg_sel(dbg_sel), .dbg_data(dbg_data),
        .AWADDR(AWADDR), .AWPROT(AWPROT), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA),   .WSTRB(WSTRB),   .WVALID(WVALID),   .WREADY(WREADY),
        .BRESP(BRESP),   .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARPROT(ARPROT), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA),   .RRESP(RRESP),   .RVALID(RVALID),   .RREADY(RREADY)
    );

    //--------------------------------------------------------------------------
    // checking
    //--------------------------------------------------------------------------
    integer errors = 0;
    task check(input [511:0] name, input [31:0] got, input [31:0] exp);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL t=%0t  %0s: got %h, expected %h", $time, name, got, exp);
            end
        end
    endtask

    initial begin                                   // watchdog
        #40_000_000;
        $display("TB_BRIDGE: TIMEOUT");
        $finish;
    end

    //--------------------------------------------------------------------------
    // UART model: PC -> FPGA
    //--------------------------------------------------------------------------
    task send_byte(input [7:0] b);
        integer i;
        begin
            rx <= 1'b0;                              repeat (CPB) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                rx <= b[i];                          repeat (CPB) @(posedge clk);
            end
            rx <= 1'b1;                              repeat (CPB) @(posedge clk);
        end
    endtask

    // UART model: FPGA -> PC. A monitor decodes every byte into a queue.
    reg [7:0] rxq [0:1023];
    integer   rx_wp = 0, rx_rp = 0;
    reg [7:0] mb;
    reg [7:0] dummy;
    integer   mi;
    always begin
        @(negedge tx);
        repeat (CPB + CPB/2) @(posedge clk);         // middle of data bit 0
        for (mi = 0; mi < 8; mi = mi + 1) begin
            mb[mi] = tx;
            repeat (CPB) @(posedge clk);
        end
        if (tx !== 1'b1) begin                       // now in the middle of the stop bit
            errors = errors + 1;
            $display("FAIL t=%0t  UART framing error on tx", $time);
        end
        rxq[rx_wp] = mb;
        rx_wp = rx_wp + 1;
    end

    task recv_byte(output [7:0] b);
        begin
            wait (rx_wp > rx_rp);
            b     = rxq[rx_rp];
            rx_rp = rx_rp + 1;
        end
    endtask

    //--------------------------------------------------------------------------
    // one PC transaction: send the 11-byte packet, collect the 6-byte reply
    //--------------------------------------------------------------------------
    reg [7:0]  r_hdr, r_b1;
    reg [31:0] r_data;
    task xfer(input [7:0] ctrl, input [3:0] strb, input [31:0] addr, input [31:0] data);
        reg [7:0] b;
        integer i;
        begin
            send_byte(8'hA5);
            send_byte(ctrl);
            send_byte({4'd0, strb});
            send_byte(addr[31:24]);  send_byte(addr[23:16]);
            send_byte(addr[15:8]);   send_byte(addr[7:0]);
            send_byte(data[31:24]);  send_byte(data[23:16]);
            send_byte(data[15:8]);   send_byte(data[7:0]);
            recv_byte(r_hdr);
            recv_byte(r_b1);
            r_data = 32'd0;
            for (i = 0; i < 4; i = i + 1) begin
                recv_byte(b);
                r_data = {r_data[23:0], b};
            end
            check("reply header", r_hdr, 32'h5A);
        end
    endtask

    // shadow model of the 8 registers, so every test can be checked against it
    reg [31:0] model [0:7];
    integer k;

    task pc_write(input [31:0] addr, input [31:0] data, input [3:0] strb,
                  input [1:0] order, input [1:0] exp_resp);
        reg [31:0] t;
        integer j;
        begin
            xfer({5'd0, order, 1'b1}, strb, addr, data);
            check("write resp", r_b1, {30'd0, exp_resp});
            if (exp_resp == 2'b00) begin
                t = model[addr[4:2]];
                for (j = 0; j < 4; j = j + 1)
                    if (strb[j]) t[8*j +: 8] = data[8*j +: 8];
                model[addr[4:2]] = t;
            end
        end
    endtask

    task pc_read(input [31:0] addr, input [31:0] exp_data, input [1:0] exp_resp);
        begin
            xfer(8'h00, 4'h0, addr, 32'd0);
            check("read resp", r_b1, {30'd0, exp_resp});
            check("read data", r_data, exp_data);
        end
    endtask

    // compare all 8 registers against the model through the debug port
    task check_regs(input [511:0] where);
        integer j;
        begin
            for (j = 0; j < 8; j = j + 1) begin
                dbg_sel = j[2:0];
                #1;
                if (dbg_data !== model[j]) begin
                    errors = errors + 1;
                    $display("FAIL t=%0t  %0s: dbg register %0d = %h, expected %h",
                             $time, where, j, dbg_data, model[j]);
                end
            end
        end
    endtask

    task clear_model;
        integer j;
        begin for (j = 0; j < 8; j = j + 1) model[j] = 32'd0; end
    endtask

    //--------------------------------------------------------------------------
    // main
    //--------------------------------------------------------------------------
    integer n;
    reg [31:0] v;
    initial begin
        clear_model;
        repeat (20) @(posedge clk);
        ARESETn = 1'b1;
        repeat (20) @(posedge clk);

        //---------------- T1: write / read every register ----------------------
        $display("TB_BRIDGE: T1 write and read all 8 registers");
        check_regs("after reset");
        for (n = 0; n < 8; n = n + 1)
            pc_write(n*4, 32'h1000_0001 * (n + 1) + 32'h0000_0A00, 4'hF, 2'b00, 2'b00);
        for (n = 0; n < 8; n = n + 1)
            pc_read(n*4, model[n], 2'b00);
        check_regs("T1");

        //---------------- T2: the three AW/W orders ----------------------------
        $display("TB_BRIDGE: T2 AW/W orders");
        pc_write(32'h00, 32'hCAFE0001, 4'hF, 2'b00, 2'b00);
        pc_write(32'h04, 32'hCAFE0002, 4'hF, 2'b01, 2'b00);
        pc_write(32'h08, 32'hCAFE0003, 4'hF, 2'b10, 2'b00);
        pc_read(32'h00, 32'hCAFE0001, 2'b00);
        pc_read(32'h04, 32'hCAFE0002, 2'b00);
        pc_read(32'h08, 32'hCAFE0003, 2'b00);
        check_regs("T2");

        //---------------- T3: byte strobes -------------------------------------
        $display("TB_BRIDGE: T3 WSTRB");
        pc_write(32'h10, 32'h11223344, 4'hF, 2'b00, 2'b00);
        pc_write(32'h10, 32'hEEEEEEEE, 4'b0101, 2'b10, 2'b00);
        pc_read(32'h10, 32'h11EE33EE, 2'b00);
        for (n = 0; n < 16; n = n + 1) begin
            pc_write(32'h14, 32'h0000_0000, 4'hF, 2'b00, 2'b00);
            pc_write(32'h14, 32'hA1B2C3D4, n[3:0], 2'b00, 2'b00);
            pc_read(32'h14, model[5], 2'b00);
        end
        check_regs("T3");

        //---------------- T4: bad addresses ------------------------------------
        $display("TB_BRIDGE: T4 SLVERR");
        pc_write(32'h20, 32'hDEADBEEF, 4'hF, 2'b00, 2'b10);
        pc_write(32'h12, 32'hDEADBEEF, 4'hF, 2'b00, 2'b10);
        pc_write(32'h80000000, 32'hDEADBEEF, 4'hF, 2'b00, 2'b10);
        pc_read(32'h20, 32'd0, 2'b10);
        pc_read(32'h12, 32'd0, 2'b10);
        pc_read(32'h80000000, 32'd0, 2'b10);
        pc_write(32'h1C, 32'h1C1C1C1C, 4'hF, 2'b00, 2'b00);     // last valid address still works
        pc_read(32'h1C, 32'h1C1C1C1C, 2'b00);
        check_regs("T4");

        //---------------- T5: self-test from the PC ----------------------------
        $display("TB_BRIDGE: T5 status and self-test from the PC");
        xfer(8'h40, 4'h0, 32'd0, 32'd0);                         // status only
        check("status idle {pass,fail,busy,done,0}", r_b1 & 8'hF8, 32'h00);
        check("status err_count", r_data, 32'd0);
        xfer(8'h80, 4'h0, 32'd0, 32'd0);                         // start self-test
        wait (test_done);                                        // (the real Python polls status)
        repeat (10) @(posedge clk);
        xfer(8'h40, 4'h0, 32'd0, 32'd0);
        check("status after test {pass,fail,busy,done,0}", r_b1 & 8'hF8, 32'h90);   // 1001_0xxx
        check("status step after test", r_b1 & 8'h07, 32'd6);
        check("err_count after test", r_data, 32'd0);
        check("pass pin", pass, 1'b1);
        check("fail pin", fail, 1'b0);
        // what the self-test leaves behind: A = constants, B = 11EE33EE / 55667788 / 99AABBCC / 1C1C1C1C
        model[0] = 32'h11223344; model[1] = 32'h55667788; model[2] = 32'h99AABBCC; model[3] = 32'hDDEEFF00;
        model[4] = 32'h11EE33EE; model[5] = 32'h55667788; model[6] = 32'h99AABBCC; model[7] = 32'h1C1C1C1C;
        check_regs("after self-test");
        pc_read(32'h10, 32'h11EE33EE, 2'b00);                    // bridge works again
        pc_write(32'h00, 32'h12345678, 4'hF, 2'b00, 2'b00);
        pc_read(32'h00, 32'h12345678, 2'b00);
        check_regs("T5 end");

        // a second self-test from the PC without any reset (restarts cleanly)
        xfer(8'h80, 4'h0, 32'd0, 32'd0);
        repeat (50) @(posedge clk);
        wait (test_done);
        repeat (10) @(posedge clk);
        check("second run pass", pass, 1'b1);
        check("second run err_count", err_count, 32'd0);
        model[0] = 32'h11223344; model[1] = 32'h55667788; model[2] = 32'h99AABBCC; model[3] = 32'hDDEEFF00;
        model[4] = 32'h11EE33EE; model[5] = 32'h55667788; model[6] = 32'h99AABBCC; model[7] = 32'h1C1C1C1C;
        check_regs("second self-test");

        //---------------- T6: self-test from the VIO while a PC command arrives
        $display("TB_BRIDGE: T6 PC command during a VIO-started self-test");
        start_test = 1'b0;
        repeat (4) @(posedge clk);
        // send a write packet, but raise start_test just before its last byte
        send_byte(8'hA5); send_byte(8'h01); send_byte(8'h0F);
        send_byte(8'h00); send_byte(8'h00); send_byte(8'h00); send_byte(8'h08);
        send_byte(8'hBA); send_byte(8'hAD); send_byte(8'hF0);
        start_test = 1'b1;                                       // the VIO starts the test now
        send_byte(8'h0D);                                        // last byte of the packet
        recv_byte(r_hdr); recv_byte(r_b1);
        for (n = 0; n < 4; n = n + 1) recv_byte(dummy);
        check("T6 header", r_hdr, 32'h5A);
        check("T6 rejected resp", r_b1, 32'h03);                 // 11 = self-test was running
        wait (test_done);
        repeat (10) @(posedge clk);
        start_test = 1'b0;
        check("T6 self-test still passes", pass, 1'b1);
        check("T6 err_count", err_count, 32'd0);
        check_regs("T6 (rejected write changed nothing)");
        pc_write(32'h08, 32'hBAADF00D, 4'hF, 2'b00, 2'b00);     // the same write works now
        pc_read(32'h08, 32'hBAADF00D, 2'b00);
        check_regs("T6 end");

        //---------------- T7: junk and a half packet ---------------------------
        $display("TB_BRIDGE: T7 resynchronisation");
        send_byte(8'h00); send_byte(8'h5A); send_byte(8'hFF);    // junk, not 0xA5
        pc_read(32'h08, 32'hBAADF00D, 2'b00);                    // next real packet is fine
        send_byte(8'hA5); send_byte(8'h01); send_byte(8'h0F);    // half packet ...
        repeat (2600) @(posedge clk);                            // ... then silence > TMO_CLKS
        pc_write(32'h0C, 32'hFACEFACE, 4'hF, 2'b00, 2'b00);      // full packet works
        pc_read(32'h0C, 32'hFACEFACE, 2'b00);
        check_regs("T7");

        //---------------- T8: reset in the middle of a packet ------------------
        $display("TB_BRIDGE: T8 reset mid-packet");
        send_byte(8'hA5); send_byte(8'h01); send_byte(8'h0F);
        send_byte(8'h00); send_byte(8'h00);
        ARESETn = 1'b0;
        repeat (4) @(posedge clk);
        ARESETn = 1'b1;
        repeat (20) @(posedge clk);
        clear_model;                                             // reset clears the registers
        check_regs("after reset");
        check("pass cleared", pass, 1'b0);
        check("rx queue empty", rx_wp - rx_rp, 32'd0);
        pc_write(32'h00, 32'h0BADCAFE, 4'hF, 2'b00, 2'b00);
        pc_read(32'h00, 32'h0BADCAFE, 2'b00);
        check_regs("T8");

        //---------------- T9: 7-segment decoder --------------------------------
        $display("TB_BRIDGE: T9 seg7");
        seg_test;

        if (errors == 0) $display("TB_BRIDGE: ALL TESTS PASSED");
        else             $display("TB_BRIDGE: %0d ERRORS", errors);
        $finish;
    end

    //--------------------------------------------------------------------------
    // seg7 decoder test (separate small instance with a fast refresh)
    //--------------------------------------------------------------------------
    reg  [15:0] seg_val = 16'h0000;
    wire [6:0]  seg_o;
    wire [3:0]  an_o;
    wire        dp_o;
    seg7 #(.REFRESH_BITS(6)) u_seg (.clk(clk), .value(seg_val), .seg(seg_o), .an(an_o), .dp(dp_o));

    function [6:0] seg_exp(input [3:0] d);
        case (d)
            4'h0: seg_exp = 7'b1000000;  4'h1: seg_exp = 7'b1111001;
            4'h2: seg_exp = 7'b0100100;  4'h3: seg_exp = 7'b0110000;
            4'h4: seg_exp = 7'b0011001;  4'h5: seg_exp = 7'b0010010;
            4'h6: seg_exp = 7'b0000010;  4'h7: seg_exp = 7'b1111000;
            4'h8: seg_exp = 7'b0000000;  4'h9: seg_exp = 7'b0010000;
            4'hA: seg_exp = 7'b0001000;  4'hB: seg_exp = 7'b0000011;
            4'hC: seg_exp = 7'b1000110;  4'hD: seg_exp = 7'b0100001;
            4'hE: seg_exp = 7'b0000110;  default: seg_exp = 7'b0001110;
        endcase
    endfunction

    task seg_test;
        integer d, c;
        reg [3:0] seen;
        begin
            for (d = 0; d < 16; d = d + 1) begin
                seg_val = {4{d[3:0]}};
                seen = 4'd0;
                repeat (4) @(posedge clk);
                for (c = 0; c < 80; c = c + 1) begin
                    @(posedge clk); #1;
                    check("seg pattern", seg_o, seg_exp(d[3:0]));
                    case (an_o)
                        4'b1110: seen[0] = 1'b1;
                        4'b1101: seen[1] = 1'b1;
                        4'b1011: seen[2] = 1'b1;
                        4'b0111: seen[3] = 1'b1;
                        default: begin
                            errors = errors + 1;
                            $display("FAIL t=%0t  seg7 an = %b is not one-hot-low", $time, an_o);
                        end
                    endcase
                end
                check("all four digits were enabled", seen, 32'hF);
            end
            check("dp off", dp_o, 1'b1);
            // digit order: left digit = value[15:12]
            seg_val = 16'h1234;
            repeat (4) @(posedge clk);
            for (c = 0; c < 80; c = c + 1) begin
                @(posedge clk); #1;
                case (an_o)
                    4'b0111: check("left digit = 1",  seg_o, seg_exp(4'h1));
                    4'b1011: check("digit 2 = 2",     seg_o, seg_exp(4'h2));
                    4'b1101: check("digit 3 = 3",     seg_o, seg_exp(4'h3));
                    4'b1110: check("right digit = 4", seg_o, seg_exp(4'h4));
                    default: ;
                endcase
            end
        end
    endtask

endmodule
