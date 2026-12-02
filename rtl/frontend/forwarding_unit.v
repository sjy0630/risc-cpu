// forwarding_unit.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module forwarding_unit #(
    parameter integer ENABLE_FORWARDING = 1
) (
    input wire [4:0] ex_rs1, // EX 阶段源寄存器 1
    input wire [4:0] ex_rs2, // EX 阶段源寄存器 2
    input wire ex_valid, // EX 指令有效
    input wire ex_uses_rs1, // EX 真正读取 rs1
    input wire ex_uses_rs2, // EX 真正读取 rs2
    input wire [4:0] mem_rs2, // MEM 阶段源寄存器 2（用于 sw 写数据前递）
    input wire mem_mem_write, // MEM 指令为 Store；门控 Store 数据前递
    input wire mem_valid, // EX/MEM 阶段指令有效标志
    input wire mem_reg_write, // EX/MEM 阶段指令是否写回寄存器
    input wire mem_forward_valid, // MEM 阶段前递数据是否已就绪（本架构所有 Load 在 MEM 均为 0，统一从 WB 前递）
    input wire [4:0] mem_rd, // EX/MEM 阶段目标寄存器
    input wire wb_valid, // MEM/WB 阶段指令有效标志
    input wire wb_reg_write, // MEM/WB 阶段指令是否写回寄存器
    input wire [4:0] wb_rd, // MEM/WB 阶段目标寄存器
    output wire [1:0] fwd_a_sel, // EX 阶段操作数 A 前递选择 (FWD_NONE / EXMEM / MEMWB)
    output wire [1:0] fwd_b_sel, // EX 阶段操作数 B 前递选择 (FWD_NONE / EXMEM / MEMWB)
    output wire fwd_mem_sel // MEM 阶段 sw 写数据前递选择：0 = 原始 store_data，1 = wb_write_data
);

    // TODO: implement newest-writer priority, unavailable Load handling and Store-data forwarding.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
