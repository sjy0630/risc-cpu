// id_stage.v - 译码、立即数、寄存器堆与 ID/EX 寄存器。
// Source: docs/Interface.md (v2.3).
`default_nettype none
`include "riscv_defines.vh"

module id_stage #(
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0
) (
    input wire clk, rst_n, stall_ex, flush_ex,
    input  wire        id_valid,
    input  wire [31:0] id_pc, id_pc_plus4, id_inst, id_pred_next_pc,

    // WB 同拍旁路由 regfile 处理。
    input wire        wb_we,
    input wire [4:0]  wb_rd,
    input wire [31:0] wb_data,

    // 冒险检测要看当前 ID 指令，不能用下一拍的 EX 字段。
    output wire [4:0]  id_rs1, id_rs2,
    output wire        id_mem_read, id_mem_write, id_is_sys_inst, id_uses_rs1,
    output wire        id_uses_rs2,

    // 下面所有 ex_* 输出都来自同一个 ID/EX 寄存器。
    output wire        ex_valid,
    output wire [31:0] ex_pred_next_pc, ex_pc, ex_pc_plus4, ex_rdata1, ex_rdata2, ex_imm,
    output wire [4:0]  ex_rs1, ex_rs2, ex_rd,
    output wire        ex_mem_read, ex_mem_write,
    output wire [2:0]  ex_mem_width,
    output wire        ex_is_ecall, ex_is_sys_inst, ex_reg_write,
    output wire [1:0]  ex_wb_sel,
    output wire        ex_uses_rs1, ex_uses_rs2,
    output wire [5:0]  ex_alu_ctrl, ex_branch_ctrl,
    output wire [3:0]  ex_md_ctrl,
    output wire [14:0] ex_csr_ctrl,
    output wire [2:0]  ex_sys_ctrl
);

    wire [2:0] id_imm_type;
    wire [31:0] id_rdata1, id_rdata2, id_imm;
    wire [4:0]  id_rd;
    wire [11:0] id_csr_addr;
    wire [3:0]  id_alu_op;
    wire        id_alu_src_a, id_alu_src_b, id_is_md;
    wire [2:0]  id_md_op;
    wire        id_is_branch;
    wire [2:0]  id_branch_op;
    wire        id_is_jal, id_is_jalr;
    wire [2:0]  id_mem_width;
    wire [1:0]  id_csr_op;
    wire        id_csr_imm_en, id_is_ecall, id_is_ebreak, id_is_mret, id_reg_write;
    wire [1:0]  id_wb_sel;
    wire        id_illegal_inst;

    decoder #(
        .ENABLE_M(ENABLE_M), .ENABLE_CSR(ENABLE_CSR)
    ) u_decoder (
        .inst(id_inst), .imm_type(id_imm_type),
        .rs1(id_rs1), .rs2(id_rs2), .rd(id_rd), .csr_addr(id_csr_addr), .alu_op(id_alu_op),
        .alu_src_a(id_alu_src_a), .alu_src_b(id_alu_src_b), .is_md(id_is_md), .md_op(id_md_op),
        .is_branch(id_is_branch), .branch_op(id_branch_op), .is_jal(id_is_jal), .is_jalr(id_is_jalr),
        .mem_read(id_mem_read), .mem_write(id_mem_write), .mem_width(id_mem_width),
        .csr_op(id_csr_op), .csr_imm_en(id_csr_imm_en), .is_ecall(id_is_ecall),
        .is_ebreak(id_is_ebreak), .is_mret(id_is_mret), .is_sys_inst(id_is_sys_inst),
        .reg_write(id_reg_write), .wb_sel(id_wb_sel), .uses_rs1(id_uses_rs1), .uses_rs2(id_uses_rs2),
        .illegal_inst(id_illegal_inst)
    );

    imm_gen u_imm_gen (
        .inst(id_inst), .imm_type(id_imm_type), .imm(id_imm)
    );

    regfile u_regfile (
        .clk(clk), .rst_n(rst_n),
        .raddr1(id_rs1), .raddr2(id_rs2), .rdata1(id_rdata1), .rdata2(id_rdata2),
        .we(wb_we), .waddr(wb_rd), .wdata(wb_data)
    );

    // 同类字段仅在跨模块时成组传递。两端都按名字拼接，避免手算位偏移。
    wire [3:0]  ex_alu_op;
    wire        ex_alu_src_a, ex_alu_src_b, ex_is_branch;
    wire [2:0]  ex_branch_op;
    wire        ex_is_jal, ex_is_jalr, ex_is_md;
    wire [2:0]  ex_md_op;
    wire [11:0] ex_csr_addr;
    wire [1:0]  ex_csr_op;
    wire        ex_csr_imm_en, ex_is_ebreak, ex_is_mret, ex_illegal_inst;
    assign ex_alu_ctrl = {ex_alu_op, ex_alu_src_a, ex_alu_src_b};
    assign ex_branch_ctrl = {ex_is_branch, ex_branch_op, ex_is_jal, ex_is_jalr};
    assign ex_md_ctrl = {ex_is_md, ex_md_op};
    assign ex_csr_ctrl = {ex_csr_addr, ex_csr_op, ex_csr_imm_en};
    assign ex_sys_ctrl = {ex_is_ebreak, ex_is_mret, ex_illegal_inst};

    id_ex_reg u_id_ex (
        .clk(clk), .rst_n(rst_n), .stall_ex(stall_ex), .flush_ex(flush_ex),
        .in_valid(id_valid), .in_pred_next_pc(id_pred_next_pc), .in_pc(id_pc),
        .in_pc_plus4(id_pc_plus4), .in_rdata1(id_rdata1), .in_rdata2(id_rdata2), .in_imm(id_imm),
        .in_rs1(id_rs1), .in_rs2(id_rs2), .in_rd(id_rd), .in_csr_addr(id_csr_addr),
        .in_alu_op(id_alu_op), .in_alu_src_a(id_alu_src_a), .in_alu_src_b(id_alu_src_b),
        .in_is_md(id_is_md), .in_md_op(id_md_op), .in_is_branch(id_is_branch),
        .in_branch_op(id_branch_op), .in_is_jal(id_is_jal), .in_is_jalr(id_is_jalr),
        .in_mem_read(id_mem_read), .in_mem_write(id_mem_write), .in_mem_width(id_mem_width),
        .in_csr_op(id_csr_op), .in_csr_imm_en(id_csr_imm_en), .in_is_ecall(id_is_ecall),
        .in_is_ebreak(id_is_ebreak), .in_is_mret(id_is_mret), .in_is_sys_inst(id_is_sys_inst),
        .in_reg_write(id_reg_write), .in_wb_sel(id_wb_sel), .in_uses_rs1(id_uses_rs1),
        .in_uses_rs2(id_uses_rs2), .in_illegal_inst(id_illegal_inst),

        .id_ex_valid(ex_valid), .id_ex_pred_next_pc(ex_pred_next_pc), .id_ex_pc(ex_pc),
        .id_ex_pc_plus4(ex_pc_plus4), .id_ex_rdata1(ex_rdata1), .id_ex_rdata2(ex_rdata2),
        .id_ex_imm(ex_imm), .id_ex_rs1(ex_rs1), .id_ex_rs2(ex_rs2), .id_ex_rd(ex_rd),
        .id_ex_csr_addr(ex_csr_addr), .id_ex_alu_op(ex_alu_op), .id_ex_alu_src_a(ex_alu_src_a),
        .id_ex_alu_src_b(ex_alu_src_b), .id_ex_is_md(ex_is_md), .id_ex_md_op(ex_md_op),
        .id_ex_is_branch(ex_is_branch), .id_ex_branch_op(ex_branch_op), .id_ex_is_jal(ex_is_jal),
        .id_ex_is_jalr(ex_is_jalr), .id_ex_mem_read(ex_mem_read), .id_ex_mem_write(ex_mem_write),
        .id_ex_mem_width(ex_mem_width), .id_ex_csr_op(ex_csr_op), .id_ex_csr_imm_en(ex_csr_imm_en),
        .id_ex_is_ecall(ex_is_ecall), .id_ex_is_ebreak(ex_is_ebreak), .id_ex_is_mret(ex_is_mret),
        .id_ex_is_sys_inst(ex_is_sys_inst), .id_ex_reg_write(ex_reg_write), .id_ex_wb_sel(ex_wb_sel),
        .id_ex_uses_rs1(ex_uses_rs1), .id_ex_uses_rs2(ex_uses_rs2),
        .id_ex_illegal_inst(ex_illegal_inst)
    );
endmodule

`default_nettype wire
