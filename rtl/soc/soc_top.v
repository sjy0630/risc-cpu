// soc_top.v - Basys3 板级顶层。
// Source: docs/Interface.md (v2.3).
// Owner: C. 默认位宽按 Basys3 风格预留，板级端口与 Basys3 XDC 对齐。
`default_nettype none
`include "riscv_defines.vh"
`include "mem_init_path.vh"

module soc_top #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer ENABLE_FORWARDING = 1,
    parameter integer BPU_MODE = 0,
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0,
    parameter integer SW_WIDTH = 16,
    parameter integer BTN_WIDTH = 4,
    parameter integer LED_WIDTH = 16,
    parameter integer DIGIT_WIDTH = 4,
    parameter IMEM_FILE = `BOARD_IMEM,
    parameter integer CLK_HZ = 100_000_000,
    parameter DMEM_FILE = `BOARD_DMEM
) (
    input wire clk,
    input wire rst, // BTNC, active high
    input wire [SW_WIDTH-1:0] sw,
    input wire [BTN_WIDTH-1:0] btn,
    output wire [LED_WIDTH-1:0] led,
    output wire [6:0] seg,
    output wire [DIGIT_WIDTH-1:0] an,
    output wire dp
);

    // Synchronize the board reset; the core continues to use active-low rst_n.
    (* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], rst};
    end
    wire rst_n = ~rst_sync[1];

    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_st_addr, dmem_wdata, dmem_rdata;
    wire imem_en, dmem_en, dmem_re;
    wire [3:0] dmem_we;

    cpu_top #(
        .RESET_PC(RESET_PC), .ENABLE_FORWARDING(ENABLE_FORWARDING),
        .BPU_MODE(BPU_MODE), .ENABLE_M(ENABLE_M), .ENABLE_CSR(ENABLE_CSR)
    ) u_cpu (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_en(imem_en), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_st_addr(dmem_st_addr),
        .dmem_en(dmem_en), .dmem_re(dmem_re),
        .dmem_we(dmem_we), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        // 调试端口留给整核仿真，不占用板上引脚。
        .halt(), .halt_pc(), .halt_reason(), .debug_wb_valid(), .debug_wb_pc(),
        .debug_wb_rf_we(), .debug_wb_rf_wnum(), .debug_wb_rf_wdata(),
        .debug_trap_valid(), .debug_trap_pc(), .debug_trap_cause()
    );

    // DMEM 4096 字；IMEM 为只读 ROM，第一个字对应 RESET_PC，DMEM 从字节地址 0 开始。
    localparam integer ADDR_W = 12;      // DMEM 4096 字
    localparam integer IMEM_AW = 11;     // IMEM 2048 字
    localparam [27:0] MMIO_BASE_HI = 28'h400_0000; // 0x4000_0000 >> 4

    rom_sp #(.ADDR_W(IMEM_AW), .INIT_FILE(IMEM_FILE)) u_imem (
        .clk(clk), .en(imem_en), .addr(imem_addr - RESET_PC),
        .rdata(imem_rdata)
    );

    // 读译码来自 EX 级地址（dmem_addr）；写译码来自 EX/MEM 寄存器输出的 Store 地址
    // （dmem_st_addr）。这样地址区域比较不会落在 BRAM 使能 / MMIO 写使能的组合路径上。
    wire ram_hit_rd = (dmem_addr[31:ADDR_W+2] == 0);
    wire io_hit_rd  = (dmem_addr[31:4] == MMIO_BASE_HI);
    wire ram_hit_st = (dmem_st_addr[31:ADDR_W+2] == 0);
    wire [31:0] ram_data, io_data;
    wire [15:0] seg_val;

    // BRAM 读使能只接 dmem_en；写使能由寄存后的 Store 地址译码门控，MMIO 写不会误写 BRAM。
    bram_sp #(.ADDR_W(ADDR_W), .INIT_FILE(DMEM_FILE)) u_dmem (
        .clk(clk), .en(dmem_en), .we(dmem_we & {4{ram_hit_st}}),
        .addr(dmem_addr), .wdata(dmem_wdata), .rdata(ram_data)
    );

    mmio #(.DEBOUNCE_MAX(CLK_HZ / 100)) u_mmio (
        .clk(clk), .rst_n(rst_n), .dmem_addr(dmem_addr), .wr_addr(dmem_st_addr),
        .dmem_en(dmem_en), .dmem_re(dmem_re),
        .dmem_we(dmem_we), .dmem_wdata(dmem_wdata), .dmem_rdata(io_data),
        .hit(), .sw(sw), .btn(btn), .led(led), .seg_val(seg_val)
    );

    // 响应晚一拍，选择信号必须与读数据一起保持。未映射地址读零、忽略写。
    reg ram_read_q, io_read_q;
    always @(posedge clk) begin
        if (!rst_n) begin
            ram_read_q <= 1'b0;
            io_read_q <= 1'b0;
        end else if (dmem_re) begin
            ram_read_q <= ram_hit_rd;
            io_read_q <= io_hit_rd;
        end
    end
    assign dmem_rdata = io_read_q ? io_data : ram_read_q ? ram_data : 32'd0;

    seg_scan #(.CLK_HZ(CLK_HZ)) u_seg (
        .clk(clk), .rst_n(rst_n), .val(seg_val), .an(an), .seg(seg), .dp(dp)
    );
endmodule

`default_nettype wire
