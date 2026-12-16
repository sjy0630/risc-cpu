// tb_mmio.v - unit testbench for mmio.v (SWITCH / BUTTON / LED / SEG).
// Source: docs/Interface.md (v2.3) §6.3. Owner: C.
`default_nettype none
`include "riscv_defines.vh"

module tb_mmio;

    localparam [31:0] BASE = 32'h4000_0000;
    localparam integer DEB = 4;                 // 消抖拍数：生产值 1e6，测试改小

    // ---------------- 公共 ----------------
    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    integer errors = 0;
    integer checks = 0;

    task chk32(input [31:0] exp, input [31:0] got, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (exp !== got) begin
                errors = errors + 1;
                $display("  FAIL %0s : exp=%08h got=%08h", name, exp, got);
            end
        end
    endtask

    task reset_assert;
        begin
            @(negedge clk); rst_n = 1'b0;
            repeat (2) @(posedge clk);
            #1;
        end
    endtask

    task wait_cyc(input integer n);
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) @(negedge clk);
        end
    endtask

    // ---------------- DUT ----------------
    reg  [31:0] s_addr  = 32'b0;
    reg         s_en    = 1'b0;
    reg         s_re    = 1'b0;
    reg  [3:0]  s_we    = 4'b0;
    reg  [31:0] s_wdata = 32'b0;
    reg  [15:0] s_sw    = 16'b0;
    reg  [3:0]  s_btn   = 4'b0;
    wire [31:0] dmem_rdata;
    wire        hit;
    wire [15:0] led;
    wire [15:0] seg_val;

    mmio #(
        .BASE         (BASE),
        .DEBOUNCE_MAX (DEB)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .dmem_addr  (s_addr),
        .wr_addr    (s_addr),
        .dmem_en    (s_en),
        .dmem_re    (s_re),
        .dmem_we    (s_we),
        .dmem_wdata (s_wdata),
        .dmem_rdata (dmem_rdata),
        .hit        (hit),
        .sw         (s_sw),
        .btn        (s_btn),
        .led        (led),
        .seg_val    (seg_val)
    );

    reg [31:0] hold;

    // 一次写：negedge 打激励，posedge 生效
    task wr(input [31:0] a, input [3:0] m, input [31:0] d);
        begin
            @(negedge clk);
            s_addr = a; s_we = m; s_wdata = d; s_en = 1'b1; s_re = 1'b0;
            @(posedge clk); #1;
            @(negedge clk); s_en = 1'b0; s_we = 4'b0;
        end
    endtask

    // 一次读：地址在 T 拍有效，rdata 在 T+1 拍有效
    task rd(input [31:0] a, output [31:0] d);
        begin
            @(negedge clk);
            s_addr = a; s_en = 1'b1; s_re = 1'b1; s_we = 4'b0;
            @(posedge clk); #1;
            d = dmem_rdata;
            @(negedge clk); s_en = 1'b0; s_re = 1'b0;
        end
    endtask

    task rd_chk(input [31:0] a, input [31:0] exp, input [8*30-1:0] name);
        reg [31:0] d;
        begin
            rd(a, d);
            chk32(exp, d, name);
        end
    endtask

    // ---------------- 主激励 ----------------
    initial begin
        #20000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        // 输入预先给好，避免 x 传播
        s_sw  = 16'hA5A5;
        s_btn = 4'b0101;

        // ============ 0. 复位态 ============
        reset_assert;
        chk32(32'h0, dmem_rdata,          "reset.rdata");
        chk32(32'h0, {16'b0, led},        "reset.led");
        chk32(32'h0, {16'b0, seg_val},    "reset.seg");

        @(negedge clk); rst_n = 1'b1;
        wait_cyc(2);                             // 让两级同步器填满

        // ============ 1. SWITCH 只读 ============
        rd_chk(BASE + 32'h0, 32'h0000_A5A5, "sw.read");

        // ============ 2. BUTTON（消抖后）============
        wait_cyc(4 * DEB);                       // 保证稳定超过 DEB 拍
        rd_chk(BASE + 32'h4, 32'h0000_0005, "btn.read");

        // ============ 3. LED 全字写读 ============
        wr(BASE + 32'h8, 4'b1111, 32'h0000_DEAD);
        rd_chk(BASE + 32'h8, 32'h0000_DEAD, "led.write_read");
        chk32(32'h0000_DEAD, {16'b0, led}, "led.pin");

        // ============ 4. SEG 全字写读 ============
        wr(BASE + 32'hC, 4'b1111, 32'h0000_1234);
        rd_chk(BASE + 32'hC, 32'h0000_1234, "seg.write_read");
        chk32(32'h0000_1234, {16'b0, seg_val}, "seg.reg");

        // ============ 5. 字节掩码 ============
        wr(BASE + 32'h8, 4'b1111, 32'h0000_BEEF);
        wr(BASE + 32'h8, 4'b0001, 32'h0000_00AA);       // SB 低字节
        rd_chk(BASE + 32'h8, 32'h0000_BEAA, "led.sb_low");
        wr(BASE + 32'h8, 4'b0010, 32'h0000_CC00);       // SB 高字节
        rd_chk(BASE + 32'h8, 32'h0000_CCAA, "led.sb_high");

        // ============ 6. 只读寄存器忽略写入 ============
        wr(BASE + 32'h0, 4'b1111, 32'hFFFF_FFFF);
        rd_chk(BASE + 32'h0, 32'h0000_A5A5, "sw.ignores_write");

        // ============ 7. 读延迟恰好 1 拍 ============
        rd(BASE + 32'h8, hold);                          // hold = 0x0000_CCAA
        @(negedge clk); s_addr = BASE + 32'hC; s_en = 1'b1; s_re = 1'b1;
        #1;
        chk32(hold, dmem_rdata, "latency.before_edge");
        @(posedge clk); #1;
        chk32(32'h0000_1234, dmem_rdata, "latency.after_edge");
        @(negedge clk); s_en = 1'b0; s_re = 1'b0;

        // ============ 8. re=0 时保持 ============
        rd(BASE + 32'hC, hold);                          // hold = 0x0000_1234
        @(negedge clk); s_addr = BASE + 32'h0; s_en = 1'b1; s_re = 1'b0;
        @(posedge clk); #1;
        chk32(hold, dmem_rdata, "hold.re0");
        @(negedge clk); s_en = 1'b0;

        // ============ 9. hit 译码边界 ============
        @(negedge clk); s_addr = BASE - 32'h4;  #1; chk32(32'h0, {31'b0, hit}, "hit.below");
        @(negedge clk); s_addr = BASE + 32'h10; #1; chk32(32'h0, {31'b0, hit}, "hit.above");
        @(negedge clk); s_addr = BASE + 32'h0;  #1; chk32(32'h1, {31'b0, hit}, "hit.inside0");
        @(negedge clk); s_addr = BASE + 32'hC;  #1; chk32(32'h1, {31'b0, hit}, "hit.insideC");
        @(negedge clk); s_addr = 32'h0;         #1; chk32(32'h0, {31'b0, hit}, "hit.zero");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire