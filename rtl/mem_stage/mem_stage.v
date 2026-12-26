// mem_stage.v - 单端口访存、MEM 前递和 MEM/WB 寄存器。
// Source: docs/Interface.md (v2.3).
`default_nettype none
`include "riscv_defines.vh"

module mem_stage (
    input wire clk, rst_n,
    input  wire        mem_valid, mem_mul_valid,
    input  wire [31:0] mem_mul_result,
    input  wire [31:0] mem_pc, mem_alu_result, mem_store_data, mem_pc_plus4,
    input  wire [31:0] mem_csr_rdata,
    input  wire [4:0]  mem_rd,
    input  wire        mem_load, mem_store,
    input  wire [2:0]  mem_width,
    input  wire        mem_reg_write,
    input  wire [1:0]  mem_wb_sel,
    input  wire        mem_is_sys_inst,
    input  wire [2:0]  mem_stop_reason,

    input  wire        ex_load_en, fwd_mem_sel,
    input  wire [31:0] ex_load_addr, wb_data,
    output wire        mem_forward_valid,
    output wire [31:0] mem_forward_data,

    output wire [31:0] dmem_addr, dmem_wdata,
    output wire        dmem_en, dmem_re,
    output wire [3:0]  dmem_we,
    input  wire [31:0] dmem_rdata,

    output wire        wb_valid,
    output wire [31:0] wb_pc, wb_alu_result, wb_load_data, wb_pc_plus4, wb_csr_rdata,
    output wire [4:0]  wb_rd,
    output wire        wb_reg_write,
    output wire [1:0]  wb_sel,
    output wire        wb_is_sys_inst,
    output wire [2:0]  wb_stop_reason
);

    // Load 在 EX 发地址，下一拍在 MEM 收数据。Store 在 MEM 写一次。
    // hazard_unit 已把相邻 Store -> Load 错开。年轻指令停机不取消较老的 Store。
    wire store_en = rst_n && mem_valid && mem_store;
    assign dmem_addr = store_en ? mem_alu_result : ex_load_addr;
    assign dmem_re = ex_load_en && !store_en;
    assign dmem_en = dmem_re || store_en;

    // Load/MUL -> Store 仅数据相关时，用 WB 的最新值替换 EX 锁存的旧值。
    wire [31:0] mem_load_data;
    lsu_align u_lsu (
        .addr_low2(mem_alu_result[1:0]), .mem_width(mem_width),
        .mem_write(store_en), .store_data_in(fwd_mem_sel ? wb_data : mem_store_data),
        .dmem_we(dmem_we), .dmem_wdata(dmem_wdata),
        .dmem_rdata(dmem_rdata), .load_data_out(mem_load_data)
    );

    // Load 与乘法只从 WB 前递。乘积仅进入 MEM/WB，避开 MEM -> EX 组合路径。
    wire [31:0] wb_result_in = mem_mul_valid ? mem_mul_result : mem_alu_result;
    assign mem_forward_valid = mem_valid && mem_reg_write && !mem_load && !mem_mul_valid;
    assign mem_forward_data = (mem_wb_sel == `WB_PC4) ? mem_pc_plus4 :
                              (mem_wb_sel == `WB_CSR) ? mem_csr_rdata : mem_alu_result;

    mem_wb_reg u_mem_wb (
        .clk(clk), .rst_n(rst_n),
        .in_valid(mem_valid), .in_pc(mem_pc), .in_alu_result(wb_result_in),
        .in_load_data(mem_load_data), .in_pc_plus4(mem_pc_plus4), .in_csr_rdata(mem_csr_rdata),
        .in_rd(mem_rd), .in_reg_write(mem_reg_write), .in_wb_sel(mem_wb_sel),
        .in_is_sys_inst(mem_is_sys_inst), .in_stop_reason(mem_stop_reason),

        .mem_wb_valid(wb_valid), .mem_wb_pc(wb_pc), .mem_wb_alu_result(wb_alu_result),
        .mem_wb_load_data(wb_load_data), .mem_wb_pc_plus4(wb_pc_plus4),
        .mem_wb_csr_rdata(wb_csr_rdata), .mem_wb_rd(wb_rd), .mem_wb_reg_write(wb_reg_write),
        .mem_wb_wb_sel(wb_sel), .mem_wb_is_sys_inst(wb_is_sys_inst),
        .mem_wb_stop_reason(wb_stop_reason)
    );
endmodule

`default_nettype wire
