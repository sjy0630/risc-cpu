// tb_seg_scan.v - unit testbench for seg_scan.v.
// Source: docs/Interface.md (v2.3) §6.3. Owner: C.
`default_nettype none

module tb_seg_scan;

    // 测试用 4 拍/位
    localparam integer CLK_HZ   = 4_000;
    localparam integer SCAN_HZ  = 1_000;
    localparam integer SCAN_DIV = CLK_HZ / SCAN_HZ;      // = 4

    // 段码期望值（共阳低有效，{g,f,e,d,c,b,a}）
    localparam [6:0] SEG_0 = 7'b1000000;
    localparam [6:0] SEG_1 = 7'b1111001;
    localparam [6:0] SEG_2 = 7'b0100100;
    localparam [6:0] SEG_3 = 7'b0110000;
    localparam [6:0] SEG_4 = 7'b0011001;
    localparam [6:0] SEG_F = 7'b0001110;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    reg  [15:0] s_val = 16'h0000;
    wire [3:0]  an;
    wire [6:0]  seg;
    wire        dp;

    seg_scan #(
        .CLK_HZ  (CLK_HZ),
        .SCAN_HZ (SCAN_HZ)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .val   (s_val),
        .an    (an),
        .seg   (seg),
        .dp    (dp)
    );

    integer errors = 0;
    integer checks = 0;
    integer k;

    task chk16(input [15:0] exp, input [15:0] got, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (exp !== got) begin
                errors = errors + 1;
                $display("  FAIL %0s : exp=%04h got=%04h", name, exp, got);
            end
        end
    endtask

    initial begin
        #20000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        // ============ 0. 复位态：第 0 位亮，显示 val[3:0] = 0 ============
        @(negedge clk); rst_n = 1'b0;
        repeat (2) @(posedge clk); #1;
        chk16(16'h000E, an,     "reset.an0");       // 1110：最右位亮
        chk16(SEG_0,    seg,    "reset.seg(0)");
        chk16(16'h0001, dp,     "reset.dp_off");

        // ============ 1. val = 16'h1234，逐位扫描 ============
        s_val = 16'h1234;
        @(negedge clk); rst_n = 1'b1; #1;
        chk16(16'h000E, an,     "scan0.an");
        chk16(SEG_4,    seg,    "scan0.seg(4)");

        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h000D, an,     "scan1.an");
        chk16(SEG_3,    seg,    "scan1.seg(3)");

        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h000B, an,     "scan2.an");
        chk16(SEG_2,    seg,    "scan2.seg(2)");

        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h0007, an,     "scan3.an");
        chk16(SEG_1,    seg,    "scan3.seg(1)");

        // ============ 2. 回绕到第 0 位 ============
        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h000E, an,     "wrap.an");
        chk16(SEG_4,    seg,    "wrap.seg(4)");

        // ============ 3. val = 16'hF0F0：0 与 F 交替 ============
        @(negedge clk); s_val = 16'hF0F0; #1;
        chk16(SEG_0,    seg,    "f0f0.d0(0)");
        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h000D, an,     "f0f0.an1");
        chk16(SEG_F,    seg,    "f0f0.d1(F)");
        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(SEG_0,    seg,    "f0f0.d2(0)");
        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(SEG_F,    seg,    "f0f0.d3(F)");

        // ============ 4. 两整帧后仍对齐到第 0 位 ============
        repeat (SCAN_DIV) @(posedge clk); #1;
        chk16(16'h000E, an,     "f0f0.wrap.an");
        repeat (4 * SCAN_DIV * 2) @(posedge clk); #1;
        chk16(16'h000E, an,     "after2frames.an");
        chk16(SEG_0,    seg,    "after2frames.seg");

        // ============ 5. 不变量：一帧内 an 必须恰好有一位为 0 ============
        for (k = 0; k < 4 * SCAN_DIV; k = k + 1) begin
            @(posedge clk); #1;
            checks = checks + 1;
            if ((an[0] + an[1] + an[2] + an[3]) !== 3) begin
                errors = errors + 1;
                $display("  FAIL an.onehot : an=%b @%0t", an, $time);
            end
        end

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire