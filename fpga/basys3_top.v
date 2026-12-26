// basys3_top.v - 可选的 Basys3 50 MHz 板级顶层。仅这里依赖 7 系列原语。
// 板载输入仍为 100 MHz，CPU、RAM 与外设共用同一个 50 MHz 时钟。
`default_nettype none
`include "mem_init_path.vh"

module basys3_top #(
`ifdef UART_BOOT
    parameter integer ENABLE_UART_BOOT = 1
`else
    parameter integer ENABLE_UART_BOOT = 0
`endif
) (
    input  wire        clk, rst,
    input  wire [15:0] sw,
    input  wire [3:0]  btn,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire [3:0]  an,
    output wire        dp,
    input  wire        uart_rx,
    output wire        uart_tx
);

    wire fb, fb_buf, clk_raw, clk_50, locked;

    `ifdef UART_BOOT
        localparam integer CFG_ENABLE_M  = 1;
        localparam integer CFG_BPU_MODE = 2;
    `else
        localparam integer CFG_ENABLE_M  = 0;
        localparam integer CFG_BPU_MODE = 0;
    `endif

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
    soc_top #(
        .CLK_HZ(50_000_000), .ENABLE_UART_BOOT(ENABLE_UART_BOOT),
        .RESET_PC(ENABLE_UART_BOOT != 0 ? 32'h0001_0000 : 32'h0000_0000),
        .ENABLE_CSR(ENABLE_UART_BOOT), .ENABLE_M(CFG_ENABLE_M), .BPU_MODE(CFG_BPU_MODE),
        .ENABLE_FORWARDING(1), .UART_CLKS_PER_BIT(434),
        .BOOT_FILE(`INIT_BOOT_ROM),
        .DMEM_FILE(ENABLE_UART_BOOT != 0 ? `INIT_BOOT_DMEM : `BOARD_DMEM)
    ) u_soc (
        .clk(clk_50), .rst(rst || !locked), .sw(sw), .btn(btn),
        .led(led), .seg(seg), .an(an), .dp(dp),
        .uart_rx(ENABLE_UART_BOOT != 0 ? uart_rx : 1'b1), .uart_tx(uart_tx)
    );
endmodule

`default_nettype wire
