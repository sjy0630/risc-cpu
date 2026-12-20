// tb_regfile.v - unit testbench for rtl/id_stage/regfile.v.
// Source: docs/Interface.md (v2.3) §3.4. Checks write, x0, same-cycle bypass and synchronous reset.
`default_nettype none

module tb_regfile;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg        rst_n = 1'b0;
    reg [4:0]  raddr1 = 5'd0, raddr2 = 5'd0;
    reg [4:0]  waddr = 5'd0;
    reg [31:0] wdata = 32'd0;
    reg        we = 1'b0;
    wire [31:0] rdata1, rdata2;

    regfile dut (
        .clk(clk), .rst_n(rst_n),
        .raddr1(raddr1), .raddr2(raddr2),
        .rdata1(rdata1), .rdata2(rdata2),
        .we(we), .waddr(waddr), .wdata(wdata)
    );

    integer errors = 0;
    integer checks = 0;
    integer i;

    task chk(input [31:0] got, input [31:0] exp, input [8*24-1:0] name);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s exp=%08h got=%08h", name, exp, got);
            end
        end
    endtask

    task wr(input [4:0] a, input [31:0] d);
        begin
            @(negedge clk); we = 1'b1; waddr = a; wdata = d;
            @(posedge clk); #1;
            @(negedge clk); we = 1'b0;
        end
    endtask

    task rd(input [4:0] a1, input [4:0] a2, input [31:0] e1, input [31:0] e2,
            input [8*24-1:0] name);
        begin
            @(negedge clk); raddr1 = a1; raddr2 = a2; #1;
            checks = checks + 2;
            if (rdata1 !== e1) begin
                errors = errors + 1;
                $display("  FAIL %0s rd1 x%0d exp=%08h got=%08h", name, a1, e1, rdata1);
            end
            if (rdata2 !== e2) begin
                errors = errors + 1;
                $display("  FAIL %0s rd2 x%0d exp=%08h got=%08h", name, a2, e2, rdata2);
            end
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        // ---------------- 同步复位：全部寄存器清零 ----------------
        @(negedge clk); rst_n = 1'b0; we = 1'b0;
        repeat (2) @(posedge clk); #1;
        for (i = 0; i < 32; i = i + 1) begin
            raddr1 = i[4:0]; raddr2 = i[4:0]; #1;
            checks = checks + 2;
            if (rdata1 !== 32'd0) begin
                errors = errors + 1;
                $display("  FAIL reset x%0d rdata1=%08h", i, rdata1);
            end
            if (rdata2 !== 32'd0) begin
                errors = errors + 1;
                $display("  FAIL reset x%0d rdata2=%08h", i, rdata2);
            end
        end
        @(negedge clk); rst_n = 1'b1;

        $display("[1] write / read back");
        wr(5'd1, 32'h1111_1111);
        wr(5'd2, 32'h2222_2222);
        wr(5'd31, 32'hFFFF_0000);
        rd(5'd1, 5'd2, 32'h1111_1111, 32'h2222_2222, "wr_rd");
        rd(5'd2, 5'd1, 32'h2222_2222, 32'h1111_1111, "wr_rd_swap");
        rd(5'd31, 5'd3, 32'hFFFF_0000, 32'h0000_0000, "wr_rd_x31_unwritten");

        $display("[2] x0 hard-wired to zero");
        // 同一拍写 x0：bypass 也不能绕过 x0 恒零
        @(negedge clk); we = 1'b1; waddr = 5'd0; wdata = 32'hDEAD_BEEF;
        raddr1 = 5'd0; raddr2 = 5'd1; #1;
        chk(rdata1, 32'h0, "x0.bypass_rd1");
        chk(rdata2, 32'h1111_1111, "x0.write_other_reg_intact");
        @(posedge clk); #1;
        @(negedge clk); we = 1'b0; raddr1 = 5'd0; raddr2 = 5'd0; #1;
        chk(rdata1, 32'h0, "x0.after_write_rd1");
        chk(rdata2, 32'h0, "x0.after_write_rd2");

        $display("[3] same-cycle write bypass");
        // 上升沿之前，we&&waddr==raddr 时读口直通 wdata
        @(negedge clk); we = 1'b1; waddr = 5'd7; wdata = 32'hA5A5_5A5A;
        raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'hA5A5_5A5A, "bypass.rd1");
        chk(rdata2, 32'hA5A5_5A5A, "bypass.rd2");
        raddr1 = 5'd7; raddr2 = 5'd8; #1;
        chk(rdata1, 32'hA5A5_5A5A, "bypass.rd1_other_addr");
        chk(rdata2, 32'h0000_0000, "bypass.rd2_unaffected_x8");
        @(posedge clk); #1;
        @(negedge clk); we = 1'b0; raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'hA5A5_5A5A, "bypass.stored_rd1");
        chk(rdata2, 32'hA5A5_5A5A, "bypass.stored_rd2");

        $display("[4] bypass gated by we");
        @(negedge clk); we = 1'b0; waddr = 5'd7; wdata = 32'h0BAD_0BAD;
        raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'hA5A5_5A5A, "nowe.rd1");
        chk(rdata2, 32'hA5A5_5A5A, "nowe.rd2");
        @(posedge clk); #1;
        @(negedge clk); raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'hA5A5_5A5A, "nowe.after_edge_rd1");
        chk(rdata2, 32'hA5A5_5A5A, "nowe.after_edge_rd2");

        $display("[5] all 31 registers independent");
        for (i = 1; i < 32; i = i + 1)
            wr(i[4:0], 32'hA000_0000 | i);
        for (i = 0; i < 32; i = i + 1) begin
            @(negedge clk);
            raddr1 = i[4:0]; raddr2 = 5'd31 - i[4:0]; #1;
            checks = checks + 2;
            if (rdata1 !== ((i == 0) ? 32'd0 : (32'hA000_0000 | i))) begin
                errors = errors + 1;
                $display("  FAIL all.rd1 x%0d exp=%08h got=%08h",
                         i, (i == 0) ? 32'd0 : (32'hA000_0000 | i), rdata1);
            end
            if (rdata2 !== (((31 - i) == 0) ? 32'd0 : (32'hA000_0000 | (31 - i)))) begin
                errors = errors + 1;
                $display("  FAIL all.rd2 x%0d exp=%08h got=%08h",
                         31 - i, ((31 - i) == 0) ? 32'd0 : (32'hA000_0000 | (31 - i)), rdata2);
            end
        end

        $display("[6] synchronous reset");
        // 仅拉低 rst_n、不产生时钟沿时，寄存器内容应保持
        @(negedge clk); rst_n = 1'b0; we = 1'b0;
        raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'hA000_0007, "sync.before_edge_rd1");
        chk(rdata2, 32'hA000_0007, "sync.before_edge_rd2");
        @(posedge clk); #1;
        @(negedge clk); raddr1 = 5'd7; raddr2 = 5'd7; #1;
        chk(rdata1, 32'h0, "sync.after_edge_rd1");
        chk(rdata2, 32'h0, "sync.after_edge_rd2");

        // 复位期间写请求被忽略
        @(negedge clk); rst_n = 1'b0; we = 1'b1; waddr = 5'd5; wdata = 32'h5555_5555;
        @(posedge clk); #1;
        @(negedge clk); we = 1'b0; rst_n = 1'b1;
        raddr1 = 5'd5; raddr2 = 5'd5; #1;
        chk(rdata1, 32'h0, "reset_during_write_rd1");
        chk(rdata2, 32'h0, "reset_during_write_rd2");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
