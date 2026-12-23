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
    parameter DMEM_FILE = `BOARD_DMEM,
    parameter integer ENABLE_UART_BOOT = 0,
    parameter integer UART_CLKS_PER_BIT = 434,
    parameter BOOT_FILE = ""
) (
    input wire clk,
    input wire rst, // BTNC, active high
    input wire [SW_WIDTH-1:0] sw,
    input wire [BTN_WIDTH-1:0] btn,
    output wire [LED_WIDTH-1:0] led,
    output wire [6:0] seg,
    output wire [DIGIT_WIDTH-1:0] an,
    output wire dp,
    input wire uart_rx,
    output wire uart_tx
);

    // Synchronize the board reset; the core continues to use active-low rst_n.
    (* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], rst};
    end
    // BTNC 可立即中止传输。软件请求在整个停止位发送完毕后才触发一次
    // 同步复位，复位本身会清除 reset_pending。时钟和存储器内容保留。
    wire boot_locked, reset_pending, tx_idle;
    wire rst_n = !rst_sync[1] && !(reset_pending && tx_idle);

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

    // 固定程序沿用原 ROM。串口模式由 Boot ROM 加载独立的应用 IMEM。
    localparam integer ADDR_W = 12;      // DMEM 4096 字
    localparam integer IMEM_AW = 11;     // IMEM 2048 字
    localparam [27:0] MMIO_BASE_HI = 28'h400_0000; // 0x4000_0000 >> 4

    wire [31:0] uart_data;
    wire app_fetch = imem_en && boot_locked && (imem_addr[31:13] == 0);
    wire app_we = (ENABLE_UART_BOOT != 0) && rst_n && !boot_locked &&
                  dmem_en && (dmem_we == 4'hf) &&
                  (dmem_st_addr[31:13] == 19'h08000) && (dmem_st_addr[1:0] == 0);

    generate
        if (ENABLE_UART_BOOT != 0) begin : g_boot
            wire [31:0] boot_data, app_data;
            wire boot_fetch = imem_en && (imem_addr[31:12] == 20'h00010);
            reg boot_read_q, app_read_q;

            // 先做完整地址译码再索引。来源与 RAM 响应同拍锁存，暂停时保持。
            rom_sp #(.ADDR_W(10), .INIT_FILE(BOOT_FILE)) u_rom (
                .clk(clk), .en(boot_fetch), .addr(imem_addr), .rdata(boot_data)
            );
            bram_sp #(.ADDR_W(IMEM_AW), .INIT_FILE("")) u_imem (
                .clk(clk), .en(app_we || app_fetch), .we({4{app_we}}),
                .addr(boot_locked ? imem_addr : dmem_st_addr),
                .wdata(dmem_wdata), .rdata(app_data)
            );
            always @(posedge clk) begin
                if (!rst_n) begin
                    boot_read_q <= 0;
                    app_read_q <= 0;
                end else if (imem_en) begin
                    boot_read_q <= boot_fetch;
                    app_read_q <= app_fetch;
                end
            end
            assign imem_rdata = boot_read_q ? boot_data : app_read_q ? app_data : 32'b0;

            uart_mmio #(.CLKS_PER_BIT(UART_CLKS_PER_BIT)) u_uart (
                .clk(clk), .rst_n(rst_n), .uart_rx(uart_rx), .uart_tx(uart_tx),
                .dmem_addr(dmem_addr), .wr_addr(dmem_st_addr),
                .dmem_en(dmem_en), .dmem_re(dmem_re), .dmem_we(dmem_we),
                .dmem_wdata(dmem_wdata), .dmem_rdata(uart_data),
                .boot_locked(boot_locked), .reset_pending(reset_pending), .tx_idle(tx_idle)
            );
        end else begin : g_fixed
            rom_sp #(.ADDR_W(IMEM_AW), .INIT_FILE(IMEM_FILE)) u_imem (
                .clk(clk), .en(imem_en), .addr(imem_addr - RESET_PC),
                .rdata(imem_rdata)
            );
            assign uart_tx = 1'b1;
            assign uart_data = 0;
            assign boot_locked = 0;
            assign reset_pending = 0;
            assign tx_idle = 1;
        end
    endgenerate

    // 读译码来自 EX 级地址（dmem_addr）；写译码来自 EX/MEM 寄存器输出的 Store 地址
    // （dmem_st_addr）。这样地址区域比较不会落在 BRAM 使能 / MMIO 写使能的组合路径上。
    wire ram_hit_rd = (dmem_addr[31:ADDR_W+2] == 0);
    wire io_hit_rd  = (dmem_addr[31:4] == MMIO_BASE_HI);
    // 串口模式低 4 KiB 永久保存 Boot 常量，软复位不会重新加载 BRAM。
    wire ram_hit_st = (dmem_st_addr[31:ADDR_W+2] == 0) &&
                      ((ENABLE_UART_BOOT == 0) || |dmem_st_addr[13:12]);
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
    // UART 读响应自身已锁存，未命中串口或启动控制寄存器时返回零。
    assign dmem_rdata = io_read_q ? io_data : ram_read_q ? ram_data : uart_data;

    seg_scan #(.CLK_HZ(CLK_HZ)) u_seg (
        .clk(clk), .rst_n(rst_n), .val(seg_val), .an(an), .seg(seg), .dp(dp)
    );
endmodule

`default_nettype wire
