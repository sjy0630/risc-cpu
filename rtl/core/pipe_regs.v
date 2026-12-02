// pipe_regs.v - four independent stage-register interface skeletons.
// Source: docs/Interface.md (v2.2). Owner: C.
// in_<field> is the upstream value; the output uses the exact documented stage prefix.
// No sequential logic yet. Outputs intentionally undriven.
`default_nettype none
`include "riscv_defines.vh"

// IF_ID payload: 129 bits.
module if_id_reg (
    input wire clk,
    input wire rst_n,
    input wire stall_id,
    input wire flush_id,
    input wire in_valid,
    input wire [31:0] in_pc,
    input wire [31:0] in_pc_plus4,
    input wire [31:0] in_inst,
    input wire [31:0] in_pred_next_pc,
    output wire if_id_valid,
    output wire [31:0] if_id_pc,
    output wire [31:0] if_id_pc_plus4,
    output wire [31:0] if_id_inst,
    output wire [31:0] if_id_pred_next_pc
);
    // TODO: synchronous low-active reset, flush, stall and payload capture.
    // Reset/flush inst to `INST_NOP and valid to zero.
endmodule

// ID_EX payload: 254 bits.
module id_ex_reg (
    input wire clk,
    input wire rst_n,
    input wire stall_ex,
    input wire flush_ex,
    input wire in_valid,
    input wire [31:0] in_pred_next_pc,
    input wire [31:0] in_pc,
    input wire [31:0] in_pc_plus4,
    input wire [31:0] in_rdata1,
    input wire [31:0] in_rdata2,
    input wire [31:0] in_imm,
    input wire [4:0] in_rs1,
    input wire [4:0] in_rs2,
    input wire [4:0] in_rd,
    input wire [11:0] in_csr_addr,
    input wire [3:0] in_alu_op,
    input wire in_alu_src_a,
    input wire in_alu_src_b,
    input wire in_is_md,
    input wire [2:0] in_md_op,
    input wire in_is_branch,
    input wire [2:0] in_branch_op,
    input wire in_is_jal,
    input wire in_is_jalr,
    input wire in_mem_read,
    input wire in_mem_write,
    input wire [2:0] in_mem_width,
    input wire [1:0] in_csr_op,
    input wire in_csr_imm_en,
    input wire in_is_ecall,
    input wire in_is_ebreak,
    input wire in_is_mret,
    input wire in_is_sys_inst,
    input wire in_reg_write,
    input wire [1:0] in_wb_sel,
    input wire in_uses_rs1,
    input wire in_uses_rs2,
    input wire in_illegal_inst,
    output wire id_ex_valid,
    output wire [31:0] id_ex_pred_next_pc,
    output wire [31:0] id_ex_pc,
    output wire [31:0] id_ex_pc_plus4,
    output wire [31:0] id_ex_rdata1,
    output wire [31:0] id_ex_rdata2,
    output wire [31:0] id_ex_imm,
    output wire [4:0] id_ex_rs1,
    output wire [4:0] id_ex_rs2,
    output wire [4:0] id_ex_rd,
    output wire [11:0] id_ex_csr_addr,
    output wire [3:0] id_ex_alu_op,
    output wire id_ex_alu_src_a,
    output wire id_ex_alu_src_b,
    output wire id_ex_is_md,
    output wire [2:0] id_ex_md_op,
    output wire id_ex_is_branch,
    output wire [2:0] id_ex_branch_op,
    output wire id_ex_is_jal,
    output wire id_ex_is_jalr,
    output wire id_ex_mem_read,
    output wire id_ex_mem_write,
    output wire [2:0] id_ex_mem_width,
    output wire [1:0] id_ex_csr_op,
    output wire id_ex_csr_imm_en,
    output wire id_ex_is_ecall,
    output wire id_ex_is_ebreak,
    output wire id_ex_is_mret,
    output wire id_ex_is_sys_inst,
    output wire id_ex_reg_write,
    output wire [1:0] id_ex_wb_sel,
    output wire id_ex_uses_rs1,
    output wire id_ex_uses_rs2,
    output wire id_ex_illegal_inst
);
    // TODO: synchronous low-active reset, flush, stall and payload capture.
    // Reset/flush (if present) clears valid and payload per contract.
endmodule

// EX_MEM payload: 183 bits.
module ex_mem_reg (
    input wire clk,
    input wire rst_n,
    input wire flush_mem,
    input wire in_valid,
    input wire [31:0] in_pc,
    input wire [31:0] in_alu_result,
    input wire [31:0] in_store_data,
    input wire [31:0] in_pc_plus4,
    input wire [31:0] in_csr_rdata,
    input wire [4:0] in_rs2,
    input wire [4:0] in_rd,
    input wire in_mem_read,
    input wire in_mem_write,
    input wire [2:0] in_mem_width,
    input wire in_reg_write,
    input wire [1:0] in_wb_sel,
    input wire in_is_sys_inst,
    input wire [2:0] in_stop_reason,
    output wire ex_mem_valid,
    output wire [31:0] ex_mem_pc,
    output wire [31:0] ex_mem_alu_result,
    output wire [31:0] ex_mem_store_data,
    output wire [31:0] ex_mem_pc_plus4,
    output wire [31:0] ex_mem_csr_rdata,
    output wire [4:0] ex_mem_rs2,
    output wire [4:0] ex_mem_rd,
    output wire ex_mem_mem_read,
    output wire ex_mem_mem_write,
    output wire [2:0] ex_mem_mem_width,
    output wire ex_mem_reg_write,
    output wire [1:0] ex_mem_wb_sel,
    output wire ex_mem_is_sys_inst,
    output wire [2:0] ex_mem_stop_reason
);
    // TODO: synchronous low-active reset, flush and payload capture.
    // Reset/flush (if present) clears valid and payload per contract.
endmodule

// MEM_WB payload: 173 bits.
module mem_wb_reg (
    input wire clk,
    input wire rst_n,
    input wire in_valid,
    input wire [31:0] in_pc,
    input wire [31:0] in_alu_result,
    input wire [31:0] in_load_data,
    input wire [31:0] in_pc_plus4,
    input wire [31:0] in_csr_rdata,
    input wire [4:0] in_rd,
    input wire in_reg_write,
    input wire [1:0] in_wb_sel,
    input wire in_is_sys_inst,
    input wire [2:0] in_stop_reason,
    output wire mem_wb_valid,
    output wire [31:0] mem_wb_pc,
    output wire [31:0] mem_wb_alu_result,
    output wire [31:0] mem_wb_load_data,
    output wire [31:0] mem_wb_pc_plus4,
    output wire [31:0] mem_wb_csr_rdata,
    output wire [4:0] mem_wb_rd,
    output wire mem_wb_reg_write,
    output wire [1:0] mem_wb_wb_sel,
    output wire mem_wb_is_sys_inst,
    output wire [2:0] mem_wb_stop_reason
);
    // TODO: synchronous low-active reset  and payload capture.
    // Reset/flush (if present) clears valid and payload per contract.
endmodule

`default_nettype wire
