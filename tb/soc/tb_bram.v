`default_nettype none
`include "mem_init_path.vh"

module tb_bram;
    localparam integer ADDR_W = 8;                      // 测试用 256 字

    reg         clk = 0, en = 0;
    reg  [3:0]  we  = 0;
    reg  [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;

    bram_sp #(
        .ADDR_W    (ADDR_W),
        .INIT_FILE (`INIT_TEST_HEX)
    ) dut (
        .clk(clk), .en(en), .we(we), .addr(addr),
        .wdata(wdata), .rdata(rdata)
    );

    always #5 clk = ~clk;                               // 100 MHz

    integer errors = 0;

    task wr(input [31:0] a, input [3:0] m, input [31:0] d);
        begin
            @(negedge clk); en = 1; we = m; addr = a; wdata = d;
            @(posedge clk); #1;                          // 写在此沿生效
            @(negedge clk); en = 0; we = 0;
        end
    endtask

    task rd_chk(input [31:0] a, input [31:0] exp, input [8*24-1:0] name);
        begin
            @(negedge clk); en = 1; we = 0; addr = a;
            @(posedge clk); #1;                          // rdata 在此沿后更新
            if (rdata !== exp) begin
                errors = errors + 1;
                $display("FAIL [%0s] addr=%08h exp=%08h got=%08h",
                         name, a, exp, rdata);
            end
            @(negedge clk); en = 0;
        end
    endtask

    reg [31:0] hold_val;

    initial begin
        #20000; $display("TB TIMEOUT"); $fatal;          // 看门狗
    end

    initial begin
        // 用例 1：整字写后读
        wr(32'h10, 4'hF, 32'hDEADBEEF);
        rd_chk(32'h10, 32'hDEADBEEF, "word write/read");

        // 用例 2：读延迟 —— 地址给出后、沿之前 rdata 不变
        hold_val = rdata;
        @(negedge clk); en = 1; we = 0; addr = 32'h00; #1;
        if (rdata !== hold_val) begin
            errors = errors + 1;
            $display("FAIL [latency] rdata changed before edge");
        end
        @(posedge clk); #1;
        if (rdata !== 32'h11223344) begin
            errors = errors + 1;
            $display("FAIL [latency] exp=11223344 got=%08h", rdata);
        end
        @(negedge clk); en = 0;

        // 用例 3：en=0 保持
        hold_val = rdata;
        @(negedge clk); en = 0; addr = 32'h04; #1;        // 换地址但 en=0
        @(posedge clk); #1;
        if (rdata !== hold_val) begin
            errors = errors + 1;
            $display("FAIL [hold] exp=%08h got=%08h", hold_val, rdata);
        end

        // 用例 4：lane 掩码（注意：addr 低 2 位不参与选 lane）
        wr(32'h00, 4'b0100, 32'h00AA0000);               // 只改 byte2
        rd_chk(32'h00, 32'h11AA3344, "byte lane 2");

        // 用例 5：两 lane 同时写
        wr(32'h00, 4'b1100, 32'hBBBB0000);
        rd_chk(32'h00, 32'hBBBB3344, "two lanes");

        // 用例 6：相邻字不串扰
        rd_chk(32'h04, 32'hDEADBEEF, "no cross-talk");

        // 用例 7：$readmemh 初值
        rd_chk(32'h08, 32'h00000013, "init mem[2]");
        rd_chk(32'h0C, 32'hA5A5A5A5, "init mem[3]");

        if (errors == 0) $display("TB PASS");
        else             $display("TB FAIL (%0d errors)", errors);
        $finish;
    end
endmodule

`default_nettype wire