// pipe_regs.v - four independent stage-register interface registers.
// Source: docs/Interface.md (v2.3). Owner: C.
// in_<field> is the upstream value; the output uses the exact documented stage prefix.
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
    output reg if_id_valid,
    output reg [31:0] if_id_pc,
    output reg [31:0] if_id_pc_plus4,
    output reg [31:0] if_id_inst,
    output reg [31:0] if_id_pred_next_pc
);
    // Reset/flush inst to `INST_NOP and valid to zero.
    always @(posedge clk) begin
        if (!rst_n || flush_id) begin
            if_id_valid             <= 1'b0;
            if_id_pc                <= 32'b0;
            if_id_pc_plus4          <= 32'b0;
            if_id_inst              <= `INST_NOP;
            if_id_pred_next_pc      <= 32'b0;
        end else if (!stall_id) begin
            if_id_valid             <= in_valid;
            if_id_pc                <= in_pc;
            if_id_pc_plus4          <= in_pc_plus4;
            if_id_inst              <= in_inst;
            if_id_pred_next_pc      <= in_pred_next_pc;
        end
    end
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
    output reg id_ex_valid,
    output reg [31:0] id_ex_pred_next_pc,
    output reg [31:0] id_ex_pc,
    output reg [31:0] id_ex_pc_plus4,
    output reg [31:0] id_ex_rdata1,
    output reg [31:0] id_ex_rdata2,
    output reg [31:0] id_ex_imm,
    output reg [4:0] id_ex_rs1,
    output reg [4:0] id_ex_rs2,
    output reg [4:0] id_ex_rd,
    output reg [11:0] id_ex_csr_addr,
    output reg [3:0] id_ex_alu_op,
    output reg id_ex_alu_src_a,
    output reg id_ex_alu_src_b,
    output reg id_ex_is_md,
    output reg [2:0] id_ex_md_op,
    output reg id_ex_is_branch,
    output reg [2:0] id_ex_branch_op,
    output reg id_ex_is_jal,
    output reg id_ex_is_jalr,
    output reg id_ex_mem_read,
    output reg id_ex_mem_write,
    output reg [2:0] id_ex_mem_width,
    output reg [1:0] id_ex_csr_op,
    output reg id_ex_csr_imm_en,
    output reg id_ex_is_ecall,
    output reg id_ex_is_ebreak,
    output reg id_ex_is_mret,
    output reg id_ex_is_sys_inst,
    output reg id_ex_reg_write,
    output reg [1:0] id_ex_wb_sel,
    output reg id_ex_uses_rs1,
    output reg id_ex_uses_rs2,
    output reg id_ex_illegal_inst
);
    // Reset/flush (if present) clears valid and payload per contract.
    always @(posedge clk) begin
        if (!rst_n || flush_ex) begin
            id_ex_valid             <= 1'b0;
            id_ex_pred_next_pc      <= 32'b0;
            id_ex_pc                <= 32'b0;
            id_ex_pc_plus4          <= 32'b0;
            id_ex_rdata1            <= 32'b0;
            id_ex_rdata2            <= 32'b0;
            id_ex_imm               <= 32'b0;
            id_ex_rs1               <= 5'b0;
            id_ex_rs2               <= 5'b0;
            id_ex_rd                <= 5'b0;
            id_ex_csr_addr          <= 12'b0;
            id_ex_alu_op            <= 4'b0;
            id_ex_alu_src_a         <= 1'b0;
            id_ex_alu_src_b         <= 1'b0;
            id_ex_is_md             <= 1'b0;
            id_ex_md_op             <= 3'b0;
            id_ex_is_branch         <= 1'b0;
            id_ex_branch_op         <= 3'b0;
            id_ex_is_jal            <= 1'b0;
            id_ex_is_jalr           <= 1'b0;
            id_ex_mem_read          <= 1'b0;
            id_ex_mem_write         <= 1'b0;
            id_ex_mem_width         <= 3'b0;
            id_ex_csr_op            <= 2'b0;
            id_ex_csr_imm_en        <= 1'b0;
            id_ex_is_ecall          <= 1'b0;
            id_ex_is_ebreak         <= 1'b0;
            id_ex_is_mret           <= 1'b0;
            id_ex_is_sys_inst       <= 1'b0;
            id_ex_reg_write         <= 1'b0;
            id_ex_wb_sel            <= 2'b0;
            id_ex_uses_rs1          <= 1'b0;
            id_ex_uses_rs2          <= 1'b0;
            id_ex_illegal_inst      <= 1'b0;
        end else if (!stall_ex) begin
            id_ex_valid             <= in_valid;
            id_ex_pred_next_pc      <= in_pred_next_pc;
            id_ex_pc                <= in_pc;
            id_ex_pc_plus4          <= in_pc_plus4;
            id_ex_rdata1            <= in_rdata1;
            id_ex_rdata2            <= in_rdata2;
            id_ex_imm               <= in_imm;
            id_ex_rs1               <= in_rs1;
            id_ex_rs2               <= in_rs2;
            id_ex_rd                <= in_rd;
            id_ex_csr_addr          <= in_csr_addr;
            id_ex_alu_op            <= in_alu_op;
            id_ex_alu_src_a         <= in_alu_src_a;
            id_ex_alu_src_b         <= in_alu_src_b;
            id_ex_is_md             <= in_is_md;
            id_ex_md_op             <= in_md_op;
            id_ex_is_branch         <= in_is_branch;
            id_ex_branch_op         <= in_branch_op;
            id_ex_is_jal            <= in_is_jal;
            id_ex_is_jalr           <= in_is_jalr;
            id_ex_mem_read          <= in_mem_read;
            id_ex_mem_write         <= in_mem_write;
            id_ex_mem_width         <= in_mem_width;
            id_ex_csr_op            <= in_csr_op;
            id_ex_csr_imm_en        <= in_csr_imm_en;
            id_ex_is_ecall          <= in_is_ecall;
            id_ex_is_ebreak         <= in_is_ebreak;
            id_ex_is_mret           <= in_is_mret;
            id_ex_is_sys_inst       <= in_is_sys_inst;
            id_ex_reg_write         <= in_reg_write;
            id_ex_wb_sel            <= in_wb_sel;
            id_ex_uses_rs1          <= in_uses_rs1;
            id_ex_uses_rs2          <= in_uses_rs2;
            id_ex_illegal_inst      <= in_illegal_inst;
        end
    end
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
    output reg ex_mem_valid,
    output reg [31:0] ex_mem_pc,
    output reg [31:0] ex_mem_alu_result,
    output reg [31:0] ex_mem_store_data,
    output reg [31:0] ex_mem_pc_plus4,
    output reg [31:0] ex_mem_csr_rdata,
    output reg [4:0] ex_mem_rs2,
    output reg [4:0] ex_mem_rd,
    output reg ex_mem_mem_read,
    output reg ex_mem_mem_write,
    output reg [2:0] ex_mem_mem_width,
    output reg ex_mem_reg_write,
    output reg [1:0] ex_mem_wb_sel,
    output reg ex_mem_is_sys_inst,
    output reg [2:0] ex_mem_stop_reason
);
    // Reset/flush (if present) clears valid and payload per contract.

    // 停机标记：valid 保持 1, stop_reason 继续下传，但屏蔽一切副作用
    wire stop_marker = (in_stop_reason != `STOP_NONE);

    always @(posedge clk) begin
        if (!rst_n || flush_mem) begin
            ex_mem_valid            <= 1'b0;
            ex_mem_pc               <= 32'b0;
            ex_mem_alu_result       <= 32'b0;
            ex_mem_store_data       <= 32'b0;
            ex_mem_pc_plus4         <= 32'b0;
            ex_mem_csr_rdata        <= 32'b0;
            ex_mem_rs2              <= 5'b0;
            ex_mem_rd               <= 5'b0;
            ex_mem_mem_read         <= 1'b0;
            ex_mem_mem_write        <= 1'b0;
            ex_mem_mem_width        <= 3'b0;
            ex_mem_reg_write        <= 1'b0;
            ex_mem_wb_sel           <= 2'b0;
            ex_mem_is_sys_inst      <= 1'b0;
            ex_mem_stop_reason      <= `STOP_NONE;
        end else begin
            ex_mem_valid            <= in_valid;
            ex_mem_pc               <= in_pc;
            ex_mem_alu_result       <= in_alu_result;
            ex_mem_store_data       <= in_store_data;
            ex_mem_pc_plus4         <= in_pc_plus4;
            ex_mem_csr_rdata        <= in_csr_rdata;
            ex_mem_rs2              <= in_rs2;
            ex_mem_rd               <= in_rd;
            ex_mem_mem_read         <= in_mem_read && !stop_marker;
            ex_mem_mem_write        <= in_mem_write && !stop_marker;
            ex_mem_mem_width        <= in_mem_width;
            ex_mem_reg_write        <= in_reg_write && !stop_marker;
            ex_mem_wb_sel           <= in_wb_sel;
            ex_mem_is_sys_inst      <= in_is_sys_inst;
            ex_mem_stop_reason      <= in_stop_reason;
        end
    end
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
    output reg mem_wb_valid,
    output reg [31:0] mem_wb_pc,
    output reg [31:0] mem_wb_alu_result,
    output reg [31:0] mem_wb_load_data,
    output reg [31:0] mem_wb_pc_plus4,
    output reg [31:0] mem_wb_csr_rdata,
    output reg [4:0] mem_wb_rd,
    output reg mem_wb_reg_write,
    output reg [1:0] mem_wb_wb_sel,
    output reg mem_wb_is_sys_inst,
    output reg [2:0] mem_wb_stop_reason
);
    // Note: cpu_top gates in_valid with !halt so no new instruction enters WB after halt.
    always @(posedge clk) begin
        if (!rst_n) begin
            mem_wb_valid            <= 1'b0;
            mem_wb_pc               <= 32'b0;
            mem_wb_alu_result       <= 32'b0;
            mem_wb_load_data        <= 32'b0;
            mem_wb_pc_plus4         <= 32'b0;
            mem_wb_csr_rdata        <= 32'b0;
            mem_wb_rd               <= 5'b0;
            mem_wb_reg_write        <= 1'b0;
            mem_wb_wb_sel           <= 2'b0;
            mem_wb_is_sys_inst      <= 1'b0;
            mem_wb_stop_reason      <= `STOP_NONE;
        end else begin
            mem_wb_valid            <= in_valid;
            mem_wb_pc               <= in_pc;
            mem_wb_alu_result       <= in_alu_result;
            mem_wb_load_data        <= in_load_data;
            mem_wb_pc_plus4         <= in_pc_plus4;
            mem_wb_csr_rdata        <= in_csr_rdata;
            mem_wb_rd               <= in_rd;
            mem_wb_reg_write        <= in_reg_write;
            mem_wb_wb_sel           <= in_wb_sel;
            mem_wb_is_sys_inst      <= in_is_sys_inst;
            mem_wb_stop_reason      <= in_stop_reason;
        end
    end
endmodule

`default_nettype wire
