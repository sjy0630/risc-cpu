// mmio.v - Basys3 memory-mapped I/O: SWITCH / BUTTON / LED / SEG.
// Source: docs/Interface.md (v2.3) §6.3.
// Owner: C.
//
// 寄存器映射（BASE 默认 0x4000_0000，必须 16 字节对齐）：
//   BASE + 0x0  SWITCH  RO  {16'b0, sw_sync}      两级同步
//   BASE + 0x4  BUTTON  RO  {28'b0, btn_stable}   两级同步 + 消抖（debounce.v）
//   BASE + 0x8  LED     RW  低 16 位输出到 LED    复位清零
//   BASE + 0xC  SEG     RW  低 16 位四位十六进制   复位清零
//
// 时序（与 bram_sp 一致）：
//   - 地址在 T 拍有效 -> dmem_rdata 在 T+1 拍有效
//   - dmem_en/dmem_re 为 0 时 dmem_rdata 保持
//   - 写在该拍上升沿生效，按 dmem_we 字节掩码更新
`default_nettype none
`include "riscv_defines.vh"

module mmio #(
    parameter [31:0] BASE = 32'h4000_0000,
    parameter integer DEBOUNCE_MAX = 1_000_000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] dmem_addr,     // 读选择地址（EX 级 Load 地址）
    input  wire [31:0] wr_addr,       // 写译码地址（EX/MEM 寄存的 Store 地址）
    input  wire        dmem_en,
    input  wire        dmem_re,
    input  wire [3:0]  dmem_we,
    input  wire [31:0] dmem_wdata,
    output reg  [31:0] dmem_rdata,
    output wire        hit,           // 组合：给 soc_top 做写门控 & 打拍
    input  wire [15:0] sw,
    input  wire [3:0]  btn,
    output wire [15:0] led,
    output wire [15:0] seg_val
);

    // 写译码只用已寄存的 Store 地址（wr_addr），读数据选择用 EX 级地址（dmem_addr）。
    // 这样 EX 地址不再进入 MMIO 写使能/CE 的组合路径。
    wire hit_w = (wr_addr[31:4] == BASE[31:4]);
    wire [1:0] sel_wr = wr_addr[3:2];
    wire [1:0] sel_rd = dmem_addr[3:2];
    assign hit = hit_w;

    // 开关输入
    reg [15:0] sw_meta, sw_sync;

    always @(posedge clk) begin
        if (!rst_n) begin
            sw_meta <= 16'b0;
            sw_sync <= 16'b0;
        end else begin
            sw_meta <= sw;
            sw_sync <= sw_meta;
        end
    end

    // 按键输入
    wire [3:0] btn_stable;

    genvar gi;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin :g_btn_debounce
            debounce #(
                .CNT_MAX (DEBOUNCE_MAX)
            ) u_btn_debounce (
                .clk    (clk),
                .rst_n  (rst_n),
                .din    (btn[gi]),
                .dout   (btn_stable[gi])
            );
        end
    endgenerate

    // 可写寄存器
    reg [31:0] led_q, seg_q;

    always @(posedge clk) begin
        if (!rst_n) begin
            led_q <= 32'b0;
            seg_q <= 32'b0;
        end else if (hit_w && dmem_en && (|dmem_we)) begin
            case (sel_wr)
                2'd2: begin     // LED
                    if (dmem_we[0])     led_q[7:0]   <= dmem_wdata[7:0];
                    if (dmem_we[1])     led_q[15:8]  <= dmem_wdata[15:8];
                    if (dmem_we[2])     led_q[23:16] <= dmem_wdata[23:16];
                    if (dmem_we[3])     led_q[31:24] <= dmem_wdata[31:24];
                end
                2'd3: begin     // SEG
                    if (dmem_we[0])     seg_q[7:0]   <= dmem_wdata[7:0];
                    if (dmem_we[1])     seg_q[15:8]  <= dmem_wdata[15:8];
                    if (dmem_we[2])     seg_q[23:16] <= dmem_wdata[23:16];
                    if (dmem_we[3])     seg_q[31:24] <= dmem_wdata[31:24];
                end
                default: begin  end       // SWITCH / BUTTON 只读
            endcase
        end
    end

    assign led = led_q[15:0];
    assign seg_val = seg_q[15:0];

    // 读数据
    reg [31:0] rdata_mux;
    always @(*) begin
        case(sel_rd)
            2'd0: rdata_mux = {16'b0, sw_sync};     // SWITCH
            2'd1: rdata_mux = {28'b0, btn_stable};  // BUTTON
            2'd2: rdata_mux = led_q;                // LED
            2'd3: rdata_mux = seg_q;                // SEG
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            dmem_rdata <= 32'b0;
        end else if (dmem_en && dmem_re) begin
            dmem_rdata <= rdata_mux;
        end
    end



endmodule
`default_nettype wire