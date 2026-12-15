// basys3_top.v - 可选的 Basys3 50 MHz 板级顶层。仅这里依赖 7 系列原语。
// 板载输入仍为 100 MHz，CPU、RAM 与外设共用同一个 50 MHz 时钟。
`default_nettype none

module basys3_top (
    input  wire        clk, rst,
    input  wire [15:0] sw,
    input  wire [3:0]  btn,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire [3:0]  an,
    output wire        dp
);

    wire fb, fb_buf, clk_raw, clk_50, locked;

    // VCO = 100 MHz * 10 = 1000 MHz，输出分频 20。
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT_F(10.0), .CLKOUT0_DIVIDE_F(20.0)
    ) u_mmcm (
        .CLKIN1(clk), .CLKFBIN(fb_buf), .CLKFBOUT(fb),
        .CLKOUT0(clk_raw), .LOCKED(locked), .RST(1'b0), .PWRDWN(1'b0)
    );
    BUFG u_fb_buf  (.I(fb), .O(fb_buf));
    BUFG u_clk_buf (.I(clk_raw), .O(clk_50));

    // soc_top 内已有两级复位同步器，锁定后才释放复位。
    soc_top #(.CLK_HZ(50_000_000)) u_soc (
        .clk(clk_50), .rst(rst || !locked), .sw(sw), .btn(btn),
        .led(led), .seg(seg), .an(an), .dp(dp)
    );
endmodule

`default_nettype wire
