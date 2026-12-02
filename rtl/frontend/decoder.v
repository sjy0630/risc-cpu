// decoder.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module decoder #(
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0
) (
    input wire [31:0] inst, // 来自 IF/ID 寄存器的 32 位指令机器码
    output wire [4:0] rs1, // 源寄存器 1 编号 (inst[19:15])
    output wire [4:0] rs2, // 源寄存器 2 编号 (inst[24:20])
    output wire [4:0] rd, // 目标寄存器编号 (inst[11:7])
    output wire uses_rs1, // 1 = 当前指令真正读取 rs1（用于精确冒险检测与前递）
    output wire uses_rs2, // 1 = 当前指令真正读取 rs2（I 型/Load/JALR/U/J 型为 0）
    output wire [11:0] csr_addr, // CSR 寄存器地址 (inst[31:20])
    output wire [2:0] imm_type, // 立即数类型编码 (IMM_I ~ IMM_Z)
    output wire [3:0] alu_op, // ALU 运算操作码
    output wire alu_src_a, // ALU 输入 A 选择：0 = rs1_data，1 = PC（用于 auipc）
    output wire alu_src_b, // ALU 输入 B 选择：0 = rs2_data，1 = imm
    output wire is_md, // 当前为 M 扩展乘除法指令
    output wire [2:0] md_op, // 乘除法具体操作编码
    output wire is_branch, // 条件分支指令 (beq/bne/blt/bge/bltu/bgeu)
    output wire [2:0] branch_op, // 分支比较类型 (funct3)
    output wire is_jal, // 无条件直接跳转 (jal)
    output wire is_jalr, // 无条件寄存器间接跳转 (jalr)
    output wire mem_read, // 数据存储器读使能 (lb/lh/lw/lbu/lhu)
    output wire mem_write, // 数据存储器写使能 (sb/sh/sw)
    output wire [2:0] mem_width, // 访存宽度与符号扩展控制 (funct3)
    output wire reg_write, // 通用寄存器堆写使能
    output wire [1:0] wb_sel, // 写回数据源选择 (WB_ALU / WB_MEM / WB_PC4 / WB_CSR)
    output wire [1:0] csr_op, // CSR 操作类型 (CSR_NOP / RW / RS / RC)
    output wire csr_imm_en, // 1 = CSR 操作数来自 5 位零扩展立即数
    output wire is_ecall, // 环境调用指令 (ecall)
    output wire is_ebreak, // 断点指令 (ebreak)
    output wire is_mret, // 机器模式异常返回指令 (mret)
    output wire is_sys_inst, // CSR / ECALL / MRET；按全流水线排空规则串行化
    output wire illegal_inst // 非法/未实现编码；写使能清零，随后产生故障停机标记
);

    // TODO: implement RV32I decoding, illegal encodings and optional M/CSR decode.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
