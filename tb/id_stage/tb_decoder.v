// tb_decoder.v - unit testbench for rtl/id_stage/decoder.v.
// Source: docs/Interface.md (v2.3) §3.2. Checks RV32I / M / CSR decode and illegal encodings.
`default_nettype none
`include "riscv_defines.vh"

module tb_decoder;

    reg [31:0] inst = `INST_NOP;

    // ---------------- 默认配置：M / CSR 关闭 ----------------
    wire [4:0]  b_rs1, b_rs2, b_rd;
    wire        b_uses_rs1, b_uses_rs2;
    wire [11:0] b_csr_addr;
    wire [2:0]  b_imm_type, b_md_op, b_branch_op, b_mem_width;
    wire [3:0]  b_alu_op;
    wire        b_alu_src_a, b_alu_src_b, b_is_md, b_is_branch, b_is_jal, b_is_jalr;
    wire        b_mem_read, b_mem_write, b_reg_write;
    wire [1:0]  b_wb_sel, b_csr_op;
    wire        b_csr_imm_en, b_is_ecall, b_is_ebreak, b_is_mret, b_is_sys_inst, b_illegal;

    dec_case #(.M(0), .CSR(0)) basic (
        .inst(inst),
        .rs1(b_rs1), .rs2(b_rs2), .rd(b_rd),
        .uses_rs1(b_uses_rs1), .uses_rs2(b_uses_rs2), .csr_addr(b_csr_addr),
        .imm_type(b_imm_type), .alu_op(b_alu_op),
        .alu_src_a(b_alu_src_a), .alu_src_b(b_alu_src_b),
        .is_md(b_is_md), .md_op(b_md_op),
        .is_branch(b_is_branch), .branch_op(b_branch_op),
        .is_jal(b_is_jal), .is_jalr(b_is_jalr),
        .mem_read(b_mem_read), .mem_write(b_mem_write), .mem_width(b_mem_width),
        .reg_write(b_reg_write), .wb_sel(b_wb_sel),
        .csr_op(b_csr_op), .csr_imm_en(b_csr_imm_en),
        .is_ecall(b_is_ecall), .is_ebreak(b_is_ebreak), .is_mret(b_is_mret),
        .is_sys_inst(b_is_sys_inst), .illegal_inst(b_illegal)
    );

    // ---------------- 完整配置：M / CSR 打开 ----------------
    wire [4:0]  f_rs1, f_rs2, f_rd;
    wire        f_uses_rs1, f_uses_rs2;
    wire [11:0] f_csr_addr;
    wire [2:0]  f_imm_type, f_md_op, f_branch_op, f_mem_width;
    wire [3:0]  f_alu_op;
    wire        f_alu_src_a, f_alu_src_b, f_is_md, f_is_branch, f_is_jal, f_is_jalr;
    wire        f_mem_read, f_mem_write, f_reg_write;
    wire [1:0]  f_wb_sel, f_csr_op;
    wire        f_csr_imm_en, f_is_ecall, f_is_ebreak, f_is_mret, f_is_sys_inst, f_illegal;

    dec_case #(.M(1), .CSR(1)) full (
        .inst(inst),
        .rs1(f_rs1), .rs2(f_rs2), .rd(f_rd),
        .uses_rs1(f_uses_rs1), .uses_rs2(f_uses_rs2), .csr_addr(f_csr_addr),
        .imm_type(f_imm_type), .alu_op(f_alu_op),
        .alu_src_a(f_alu_src_a), .alu_src_b(f_alu_src_b),
        .is_md(f_is_md), .md_op(f_md_op),
        .is_branch(f_is_branch), .branch_op(f_branch_op),
        .is_jal(f_is_jal), .is_jalr(f_is_jalr),
        .mem_read(f_mem_read), .mem_write(f_mem_write), .mem_width(f_mem_width),
        .reg_write(f_reg_write), .wb_sel(f_wb_sel),
        .csr_op(f_csr_op), .csr_imm_en(f_csr_imm_en),
        .is_ecall(f_is_ecall), .is_ebreak(f_is_ebreak), .is_mret(f_is_mret),
        .is_sys_inst(f_is_sys_inst), .illegal_inst(f_illegal)
    );

    localparam [4:0]  RS1  = 5'h15;
    localparam [4:0]  RS2  = 5'h0A;
    localparam [4:0]  RD   = 5'h1C;
    localparam [11:0] CSRA = 12'h305;

    integer errors = 0;
    integer checks = 0;

    // ---------------- 指令编码辅助 ----------------
    function [31:0] enc_r;
        input [6:0] f7;
        input [2:0] f3;
        input [4:0] rs1;
        input [4:0] rs2;
        input [4:0] rd;
        begin
            enc_r = {f7, rs2, rs1, f3, rd, 7'b0110011};
        end
    endfunction

    function [31:0] enc_i;
        input [11:0] imm;
        input [2:0]  f3;
        input [4:0]  rs1;
        input [4:0]  rd;
        input [6:0]  opc;
        begin
            enc_i = {imm, rs1, f3, rd, opc};
        end
    endfunction

    function [31:0] enc_s;
        input [11:0] imm;
        input [2:0]  f3;
        input [4:0]  rs1;
        input [4:0]  rs2;
        begin
            enc_s = {imm[11:5], rs2, rs1, f3, imm[4:0], 7'b0100011};
        end
    endfunction

    function [31:0] enc_b;
        input [12:0] imm;
        input [2:0]  f3;
        input [4:0]  rs1;
        input [4:0]  rs2;
        begin
            enc_b = {imm[12], imm[10:5], rs2, rs1, f3, imm[4:1], imm[11], 7'b1100011};
        end
    endfunction

    function [31:0] enc_u;
        input [19:0] imm;
        input [4:0]  rd;
        input [6:0]  opc;
        begin
            enc_u = {imm, rd, opc};
        end
    endfunction

    function [31:0] enc_j;
        input [20:0] imm;
        input [4:0]  rd;
        begin
            enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd, 7'b1101111};
        end
    endfunction

    // ---------------- 通用检查任务 ----------------
    task chk(input [31:0] got, input [31:0] exp, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s inst=%08h exp=%0h got=%0h", name, inst, exp, got);
            end
        end
    endtask

    task set_inst(input [31:0] v);
        begin
            inst = v;
            #1;
        end
    endtask

    // 完整配置：非控制流、非系统、非 M 指令的字段（不含访存位）
    task f_no_ctl;
        begin
            chk(f_is_md, 0, "noctl.is_md");
            chk(f_is_branch, 0, "noctl.is_branch");
            chk(f_is_jal, 0, "noctl.is_jal");
            chk(f_is_jalr, 0, "noctl.is_jalr");
            chk(f_csr_op, `CSR_NOP, "noctl.csr_op");
            chk(f_csr_imm_en, 0, "noctl.csr_imm_en");
            chk(f_is_ecall, 0, "noctl.is_ecall");
            chk(f_is_ebreak, 0, "noctl.is_ebreak");
            chk(f_is_mret, 0, "noctl.is_mret");
            chk(f_is_sys_inst, 0, "noctl.is_sys_inst");
            chk(f_illegal, 0, "noctl.illegal");
        end
    endtask

    // 完整配置：无访存副作用的指令
    task f_no_mem;
        begin
            f_no_ctl;
            chk(f_mem_read, 0, "nomem.mem_read");
            chk(f_mem_write, 0, "nomem.mem_write");
        end
    endtask

    // 完整配置：非法指令必须清除全部副作用使能
    task f_illegal_cleared;
        begin
            chk(f_illegal, 1, "ill.illegal");
            chk(f_uses_rs1, 0, "ill.uses_rs1");
            chk(f_uses_rs2, 0, "ill.uses_rs2");
            chk(f_reg_write, 0, "ill.reg_write");
            chk(f_mem_read, 0, "ill.mem_read");
            chk(f_mem_write, 0, "ill.mem_write");
            chk(f_csr_op, `CSR_NOP, "ill.csr_op");
            chk(f_csr_imm_en, 0, "ill.csr_imm_en");
            chk(f_is_md, 0, "ill.is_md");
            chk(f_is_branch, 0, "ill.is_branch");
            chk(f_is_jal, 0, "ill.is_jal");
            chk(f_is_jalr, 0, "ill.is_jalr");
            chk(f_is_ecall, 0, "ill.is_ecall");
            chk(f_is_ebreak, 0, "ill.is_ebreak");
            chk(f_is_mret, 0, "ill.is_mret");
            chk(f_is_sys_inst, 0, "ill.is_sys_inst");
        end
    endtask

    // ---------------- 各指令类型 ----------------
    task t_r_legal(input [6:0] f7, input [2:0] f3, input [3:0] aluop);
        begin
            set_inst(enc_r(f7, f3, RS1, RS2, RD));
            chk(f_rs1, RS1, "r.rs1");
            chk(f_rs2, RS2, "r.rs2");
            chk(f_rd, RD, "r.rd");
            chk(f_uses_rs1, 1, "r.uses_rs1");
            chk(f_uses_rs2, 1, "r.uses_rs2");
            chk(f_imm_type, `IMM_I, "r.imm_type");
            chk(f_alu_op, aluop, "r.alu_op");
            chk(f_alu_src_a, 0, "r.alu_src_a");
            chk(f_alu_src_b, 0, "r.alu_src_b");
            chk(f_reg_write, 1, "r.reg_write");
            chk(f_wb_sel, `WB_ALU, "r.wb_sel");
            chk(f_md_op, f3, "r.md_op");
            chk(f_branch_op, f3, "r.branch_op");
            chk(f_mem_width, f3, "r.mem_width");
            f_no_mem;
        end
    endtask

    task t_i_legal(input [11:0] imm, input [2:0] f3, input [3:0] aluop);
        begin
            set_inst(enc_i(imm, f3, RS1, RD, 7'b0010011));
            chk(f_rs1, RS1, "i.rs1");
            chk(f_rs2, imm[4:0], "i.rs2_field");
            chk(f_rd, RD, "i.rd");
            chk(f_uses_rs1, 1, "i.uses_rs1");
            chk(f_uses_rs2, 0, "i.uses_rs2");
            chk(f_imm_type, `IMM_I, "i.imm_type");
            chk(f_alu_op, aluop, "i.alu_op");
            chk(f_alu_src_a, 0, "i.alu_src_a");
            chk(f_alu_src_b, 1, "i.alu_src_b");
            chk(f_reg_write, 1, "i.reg_write");
            chk(f_wb_sel, `WB_ALU, "i.wb_sel");
            chk(f_md_op, f3, "i.md_op");
            f_no_mem;
        end
    endtask

    task t_load(input [2:0] f3);
        begin
            set_inst(enc_i(12'h123, f3, RS1, RD, 7'b0000011));
            chk(f_rs1, RS1, "ld.rs1");
            chk(f_rd, RD, "ld.rd");
            chk(f_uses_rs1, 1, "ld.uses_rs1");
            chk(f_uses_rs2, 0, "ld.uses_rs2");
            chk(f_imm_type, `IMM_I, "ld.imm_type");
            chk(f_alu_op, `ALU_ADD, "ld.alu_op");
            chk(f_alu_src_a, 0, "ld.alu_src_a");
            chk(f_alu_src_b, 1, "ld.alu_src_b");
            chk(f_mem_read, 1, "ld.mem_read");
            chk(f_mem_width, f3, "ld.mem_width");
            chk(f_reg_write, 1, "ld.reg_write");
            chk(f_wb_sel, `WB_MEM, "ld.wb_sel");
            f_no_ctl;
            chk(f_mem_write, 0, "ld.mem_write");
        end
    endtask

    task t_store(input [2:0] f3);
        begin
            set_inst(enc_s(12'h123, f3, RS1, RS2));
            chk(f_rs1, RS1, "st.rs1");
            chk(f_rs2, RS2, "st.rs2");
            chk(f_uses_rs1, 1, "st.uses_rs1");
            chk(f_uses_rs2, 1, "st.uses_rs2");
            chk(f_imm_type, `IMM_S, "st.imm_type");
            chk(f_alu_op, `ALU_ADD, "st.alu_op");
            chk(f_alu_src_a, 0, "st.alu_src_a");
            chk(f_alu_src_b, 1, "st.alu_src_b");
            chk(f_mem_write, 1, "st.mem_write");
            chk(f_mem_width, f3, "st.mem_width");
            chk(f_reg_write, 0, "st.reg_write");
            chk(f_wb_sel, `WB_ALU, "st.wb_sel");
            f_no_ctl;
            chk(f_mem_read, 0, "st.mem_read");
        end
    endtask

    task t_branch(input [2:0] f3);
        begin
            set_inst(enc_b(13'h0AA, f3, RS1, RS2));
            chk(f_rs1, RS1, "br.rs1");
            chk(f_rs2, RS2, "br.rs2");
            chk(f_uses_rs1, 1, "br.uses_rs1");
            chk(f_uses_rs2, 1, "br.uses_rs2");
            chk(f_imm_type, `IMM_B, "br.imm_type");
            chk(f_alu_op, `ALU_ADD, "br.alu_op");
            chk(f_alu_src_a, 1, "br.alu_src_a");
            chk(f_alu_src_b, 1, "br.alu_src_b");
            chk(f_is_branch, 1, "br.is_branch");
            chk(f_branch_op, f3, "br.branch_op");
            chk(f_is_jal, 0, "br.is_jal");
            chk(f_is_jalr, 0, "br.is_jalr");
            chk(f_is_md, 0, "br.is_md");
            chk(f_mem_read, 0, "br.mem_read");
            chk(f_mem_write, 0, "br.mem_write");
            chk(f_reg_write, 0, "br.reg_write");
            chk(f_wb_sel, `WB_ALU, "br.wb_sel");
            chk(f_csr_op, `CSR_NOP, "br.csr_op");
            chk(f_csr_imm_en, 0, "br.csr_imm_en");
            chk(f_is_ecall, 0, "br.is_ecall");
            chk(f_is_ebreak, 0, "br.is_ebreak");
            chk(f_is_mret, 0, "br.is_mret");
            chk(f_is_sys_inst, 0, "br.is_sys_inst");
            chk(f_illegal, 0, "br.illegal");
        end
    endtask

    task t_jal;
        begin
            set_inst(enc_j(21'h01234, RD));
            chk(f_rd, RD, "jal.rd");
            chk(f_uses_rs1, 0, "jal.uses_rs1");
            chk(f_uses_rs2, 0, "jal.uses_rs2");
            chk(f_imm_type, `IMM_J, "jal.imm_type");
            chk(f_alu_op, `ALU_ADD, "jal.alu_op");
            chk(f_alu_src_a, 1, "jal.alu_src_a");
            chk(f_alu_src_b, 1, "jal.alu_src_b");
            chk(f_is_jal, 1, "jal.is_jal");
            chk(f_is_jalr, 0, "jal.is_jalr");
            chk(f_reg_write, 1, "jal.reg_write");
            chk(f_wb_sel, `WB_PC4, "jal.wb_sel");
            chk(f_is_md, 0, "jal.is_md");
            chk(f_is_branch, 0, "jal.is_branch");
            chk(f_mem_read, 0, "jal.mem_read");
            chk(f_mem_write, 0, "jal.mem_write");
            chk(f_csr_op, `CSR_NOP, "jal.csr_op");
            chk(f_csr_imm_en, 0, "jal.csr_imm_en");
            chk(f_is_ecall, 0, "jal.is_ecall");
            chk(f_is_ebreak, 0, "jal.is_ebreak");
            chk(f_is_mret, 0, "jal.is_mret");
            chk(f_is_sys_inst, 0, "jal.is_sys_inst");
            chk(f_illegal, 0, "jal.illegal");
        end
    endtask

    task t_jalr;
        begin
            set_inst(enc_i(12'h123, 3'b000, RS1, RD, 7'b1100111));
            chk(f_rs1, RS1, "jalr.rs1");
            chk(f_rd, RD, "jalr.rd");
            chk(f_uses_rs1, 1, "jalr.uses_rs1");
            chk(f_uses_rs2, 0, "jalr.uses_rs2");
            chk(f_imm_type, `IMM_I, "jalr.imm_type");
            chk(f_alu_op, `ALU_ADD, "jalr.alu_op");
            chk(f_alu_src_a, 0, "jalr.alu_src_a");
            chk(f_alu_src_b, 1, "jalr.alu_src_b");
            chk(f_is_jalr, 1, "jalr.is_jalr");
            chk(f_is_jal, 0, "jalr.is_jal");
            chk(f_is_branch, 0, "jalr.is_branch");
            chk(f_reg_write, 1, "jalr.reg_write");
            chk(f_wb_sel, `WB_PC4, "jalr.wb_sel");
            chk(f_is_md, 0, "jalr.is_md");
            chk(f_mem_read, 0, "jalr.mem_read");
            chk(f_mem_write, 0, "jalr.mem_write");
            chk(f_csr_op, `CSR_NOP, "jalr.csr_op");
            chk(f_csr_imm_en, 0, "jalr.csr_imm_en");
            chk(f_is_ecall, 0, "jalr.is_ecall");
            chk(f_is_ebreak, 0, "jalr.is_ebreak");
            chk(f_is_mret, 0, "jalr.is_mret");
            chk(f_is_sys_inst, 0, "jalr.is_sys_inst");
            chk(f_illegal, 0, "jalr.illegal");
        end
    endtask

    task t_lui;
        begin
            set_inst(enc_u(20'hABCDE, RD, 7'b0110111));
            chk(f_rd, RD, "lui.rd");
            chk(f_uses_rs1, 0, "lui.uses_rs1");
            chk(f_uses_rs2, 0, "lui.uses_rs2");
            chk(f_imm_type, `IMM_U, "lui.imm_type");
            chk(f_alu_op, `ALU_COPYB, "lui.alu_op");
            chk(f_alu_src_a, 0, "lui.alu_src_a");
            chk(f_alu_src_b, 1, "lui.alu_src_b");
            chk(f_reg_write, 1, "lui.reg_write");
            chk(f_wb_sel, `WB_ALU, "lui.wb_sel");
            f_no_mem;
        end
    endtask

    task t_auipc;
        begin
            set_inst(enc_u(20'hABCDE, RD, 7'b0010111));
            chk(f_rd, RD, "auipc.rd");
            chk(f_uses_rs1, 0, "auipc.uses_rs1");
            chk(f_uses_rs2, 0, "auipc.uses_rs2");
            chk(f_imm_type, `IMM_U, "auipc.imm_type");
            chk(f_alu_op, `ALU_ADD, "auipc.alu_op");
            chk(f_alu_src_a, 1, "auipc.alu_src_a");
            chk(f_alu_src_b, 1, "auipc.alu_src_b");
            chk(f_reg_write, 1, "auipc.reg_write");
            chk(f_wb_sel, `WB_ALU, "auipc.wb_sel");
            f_no_mem;
        end
    endtask

    task t_csr(input [2:0] f3);
        begin
            set_inst(enc_i(CSRA, f3, RS1, RD, 7'b1110011));
            chk(f_rs1, RS1, "csr.rs1_field");
            chk(f_rd, RD, "csr.rd");
            chk(f_csr_addr, CSRA, "csr.csr_addr");
            chk(f_uses_rs1, !f3[2], "csr.uses_rs1");
            chk(f_uses_rs2, 0, "csr.uses_rs2");
            chk(f_imm_type, (f3[2] ? `IMM_Z : `IMM_I), "csr.imm_type");
            chk(f_csr_op, f3[1:0], "csr.csr_op");
            chk(f_csr_imm_en, f3[2], "csr.csr_imm_en");
            chk(f_reg_write, 1, "csr.reg_write");
            chk(f_wb_sel, `WB_CSR, "csr.wb_sel");
            chk(f_is_sys_inst, 1, "csr.is_sys_inst");
            chk(f_is_md, 0, "csr.is_md");
            chk(f_is_branch, 0, "csr.is_branch");
            chk(f_is_jal, 0, "csr.is_jal");
            chk(f_is_jalr, 0, "csr.is_jalr");
            chk(f_mem_read, 0, "csr.mem_read");
            chk(f_mem_write, 0, "csr.mem_write");
            chk(f_is_ecall, 0, "csr.is_ecall");
            chk(f_is_ebreak, 0, "csr.is_ebreak");
            chk(f_is_mret, 0, "csr.is_mret");
            chk(f_illegal, 0, "csr.illegal");
        end
    endtask

    task t_m_legal(input [2:0] f3);
        begin
            set_inst(enc_r(7'b0000001, f3, RS1, RS2, RD));
            chk(f_rs1, RS1, "md.rs1");
            chk(f_rs2, RS2, "md.rs2");
            chk(f_rd, RD, "md.rd");
            chk(f_uses_rs1, 1, "md.uses_rs1");
            chk(f_uses_rs2, 1, "md.uses_rs2");
            chk(f_imm_type, `IMM_I, "md.imm_type");
            chk(f_alu_op, `ALU_ADD, "md.alu_op");
            chk(f_alu_src_a, 0, "md.alu_src_a");
            chk(f_alu_src_b, 0, "md.alu_src_b");
            chk(f_is_md, 1, "md.is_md");
            chk(f_md_op, f3, "md.md_op");
            chk(f_reg_write, 1, "md.reg_write");
            chk(f_wb_sel, `WB_ALU, "md.wb_sel");
            chk(f_is_branch, 0, "md.is_branch");
            chk(f_is_jal, 0, "md.is_jal");
            chk(f_is_jalr, 0, "md.is_jalr");
            chk(f_mem_read, 0, "md.mem_read");
            chk(f_mem_write, 0, "md.mem_write");
            chk(f_csr_op, `CSR_NOP, "md.csr_op");
            chk(f_csr_imm_en, 0, "md.csr_imm_en");
            chk(f_is_ecall, 0, "md.is_ecall");
            chk(f_is_ebreak, 0, "md.is_ebreak");
            chk(f_is_mret, 0, "md.is_mret");
            chk(f_is_sys_inst, 0, "md.is_sys_inst");
            chk(f_illegal, 0, "md.illegal");
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        $display("[1] full decoder: R-type ALU");
        t_r_legal(7'b0000000, 3'b000, `ALU_ADD);
        t_r_legal(7'b0000000, 3'b001, `ALU_SLL);
        t_r_legal(7'b0000000, 3'b010, `ALU_SLT);
        t_r_legal(7'b0000000, 3'b011, `ALU_SLTU);
        t_r_legal(7'b0000000, 3'b100, `ALU_XOR);
        t_r_legal(7'b0000000, 3'b101, `ALU_SRL);
        t_r_legal(7'b0000000, 3'b110, `ALU_OR);
        t_r_legal(7'b0000000, 3'b111, `ALU_AND);
        t_r_legal(7'b0100000, 3'b000, `ALU_SUB);
        t_r_legal(7'b0100000, 3'b101, `ALU_SRA);

        $display("[2] full decoder: I-type ALU / shift");
        t_i_legal(12'h123, 3'b000, `ALU_ADD);
        t_i_legal(12'h123, 3'b010, `ALU_SLT);
        t_i_legal(12'h123, 3'b011, `ALU_SLTU);
        t_i_legal(12'h123, 3'b100, `ALU_XOR);
        t_i_legal(12'h123, 3'b110, `ALU_OR);
        t_i_legal(12'h123, 3'b111, `ALU_AND);
        t_i_legal({7'b0000000, 5'd3}, 3'b001, `ALU_SLL);
        t_i_legal({7'b0000000, 5'd4}, 3'b101, `ALU_SRL);
        t_i_legal({7'b0100000, 5'd5}, 3'b101, `ALU_SRA);

        $display("[3] full decoder: loads / stores");
        t_load(3'b000); t_load(3'b001); t_load(3'b010); t_load(3'b100); t_load(3'b101);
        t_store(3'b000); t_store(3'b001); t_store(3'b010);

        $display("[4] full decoder: branches");
        t_branch(3'b000); t_branch(3'b001); t_branch(3'b100);
        t_branch(3'b101); t_branch(3'b110); t_branch(3'b111);

        $display("[5] full decoder: LUI / AUIPC / JAL / JALR");
        t_lui;
        t_auipc;
        t_jal;
        t_jalr;

        $display("[6] full decoder: FENCE / EBREAK / ECALL / MRET");
        set_inst(32'h0FF0_000F); // FENCE
        chk(f_illegal, 0, "fence.illegal");
        chk(f_uses_rs1, 0, "fence.uses_rs1");
        chk(f_uses_rs2, 0, "fence.uses_rs2");
        chk(f_imm_type, `IMM_I, "fence.imm_type");
        chk(f_alu_op, `ALU_ADD, "fence.alu_op");
        chk(f_alu_src_a, 0, "fence.alu_src_a");
        chk(f_alu_src_b, 0, "fence.alu_src_b");
        chk(f_reg_write, 0, "fence.reg_write");
        chk(f_wb_sel, `WB_ALU, "fence.wb_sel");
        f_no_mem;

        set_inst(32'h0010_0073); // EBREAK，即使 CSR 打开也始终合法
        chk(f_illegal, 0, "ebreak.illegal");
        chk(f_is_ebreak, 1, "ebreak.is_ebreak");
        chk(f_is_sys_inst, 0, "ebreak.is_sys_inst");
        chk(f_reg_write, 0, "ebreak.reg_write");
        chk(f_uses_rs1, 0, "ebreak.uses_rs1");
        chk(f_uses_rs2, 0, "ebreak.uses_rs2");
        chk(f_is_ecall, 0, "ebreak.is_ecall");
        chk(f_is_mret, 0, "ebreak.is_mret");
        chk(f_is_md, 0, "ebreak.is_md");
        chk(f_is_branch, 0, "ebreak.is_branch");
        chk(f_is_jal, 0, "ebreak.is_jal");
        chk(f_is_jalr, 0, "ebreak.is_jalr");
        chk(f_mem_read, 0, "ebreak.mem_read");
        chk(f_mem_write, 0, "ebreak.mem_write");
        chk(f_csr_op, `CSR_NOP, "ebreak.csr_op");
        chk(f_csr_imm_en, 0, "ebreak.csr_imm_en");

        set_inst(32'h0000_0073); // ECALL
        chk(f_illegal, 0, "ecall.illegal");
        chk(f_is_ecall, 1, "ecall.is_ecall");
        chk(f_is_sys_inst, 1, "ecall.is_sys_inst");
        chk(f_is_mret, 0, "ecall.is_mret");
        chk(f_is_ebreak, 0, "ecall.is_ebreak");
        chk(f_reg_write, 0, "ecall.reg_write");
        chk(f_uses_rs1, 0, "ecall.uses_rs1");
        chk(f_uses_rs2, 0, "ecall.uses_rs2");
        chk(f_is_md, 0, "ecall.is_md");
        chk(f_is_branch, 0, "ecall.is_branch");
        chk(f_is_jal, 0, "ecall.is_jal");
        chk(f_is_jalr, 0, "ecall.is_jalr");
        chk(f_mem_read, 0, "ecall.mem_read");
        chk(f_mem_write, 0, "ecall.mem_write");
        chk(f_csr_op, `CSR_NOP, "ecall.csr_op");
        chk(f_csr_imm_en, 0, "ecall.csr_imm_en");

        set_inst(32'h3020_0073); // MRET
        chk(f_illegal, 0, "mret.illegal");
        chk(f_is_mret, 1, "mret.is_mret");
        chk(f_is_sys_inst, 1, "mret.is_sys_inst");
        chk(f_is_ecall, 0, "mret.is_ecall");
        chk(f_is_ebreak, 0, "mret.is_ebreak");
        chk(f_reg_write, 0, "mret.reg_write");
        chk(f_uses_rs1, 0, "mret.uses_rs1");
        chk(f_uses_rs2, 0, "mret.uses_rs2");
        chk(f_is_md, 0, "mret.is_md");
        chk(f_is_branch, 0, "mret.is_branch");
        chk(f_is_jal, 0, "mret.is_jal");
        chk(f_is_jalr, 0, "mret.is_jalr");
        chk(f_mem_read, 0, "mret.mem_read");
        chk(f_mem_write, 0, "mret.mem_write");
        chk(f_csr_op, `CSR_NOP, "mret.csr_op");
        chk(f_csr_imm_en, 0, "mret.csr_imm_en");

        $display("[7] full decoder: CSR");
        t_csr(3'b001);
        t_csr(3'b010);
        t_csr(3'b011);
        t_csr(3'b101);
        t_csr(3'b110);
        t_csr(3'b111);

        $display("[8] full decoder: M extension");
        t_m_legal(3'b000); t_m_legal(3'b001); t_m_legal(3'b010); t_m_legal(3'b011);
        t_m_legal(3'b100); t_m_legal(3'b101); t_m_legal(3'b110); t_m_legal(3'b111);

        $display("[9] full decoder: illegal encodings");
        set_inst(enc_r(7'b0100000, 3'b001, RS1, RS2, RD));
        f_illegal_cleared;
        set_inst(enc_r(7'b1111111, 3'b000, RS1, RS2, RD));
        f_illegal_cleared;
        set_inst(enc_i({7'b0100000, 5'd3}, 3'b001, RS1, RD, 7'b0010011));
        f_illegal_cleared;
        set_inst(enc_i({7'b0000001, 5'd3}, 3'b101, RS1, RD, 7'b0010011));
        f_illegal_cleared;
        set_inst(enc_i(12'h123, 3'b011, RS1, RD, 7'b0000011));
        f_illegal_cleared;
        set_inst(enc_i(12'h123, 3'b111, RS1, RD, 7'b0000011));
        f_illegal_cleared;
        set_inst(enc_s(12'h123, 3'b011, RS1, RS2));
        f_illegal_cleared;
        set_inst(enc_s(12'h123, 3'b111, RS1, RS2));
        f_illegal_cleared;
        set_inst(enc_b(13'h0AA, 3'b010, RS1, RS2));
        f_illegal_cleared;
        set_inst(enc_b(13'h0AA, 3'b011, RS1, RS2));
        f_illegal_cleared;
        set_inst(enc_i(12'h123, 3'b001, RS1, RD, 7'b1100111));
        f_illegal_cleared;
        set_inst(32'h0000_100F); // FENCE.I
        f_illegal_cleared;
        set_inst(enc_i(12'h000, 3'b100, 5'd0, 5'd0, 7'b1110011));
        f_illegal_cleared;
        set_inst(32'h1050_0073); // WFI (SYSTEM 的未实现编码)
        f_illegal_cleared;
        set_inst(32'h0000_0000);
        f_illegal_cleared;
        set_inst(32'hFFFF_FFFF);
        f_illegal_cleared;

        $display("[10] default config: M / CSR disabled");
        set_inst(enc_i(12'h123, 3'b000, RS1, RD, 7'b0010011));
        chk(b_illegal, 0, "basic.addi.legal");
        chk(b_reg_write, 1, "basic.addi.reg_write");
        chk(b_alu_op, `ALU_ADD, "basic.addi.alu_op");
        chk(b_uses_rs1, 1, "basic.addi.uses_rs1");
        chk(b_uses_rs2, 0, "basic.addi.uses_rs2");
        chk(b_rs1, RS1, "basic.addi.rs1");
        chk(b_rd, RD, "basic.addi.rd");

        set_inst(enc_r(7'b0000000, 3'b000, RS1, RS2, RD));
        chk(b_illegal, 0, "basic.add.legal");
        chk(b_reg_write, 1, "basic.add.reg_write");
        chk(b_rs1, RS1, "basic.add.rs1");
        chk(b_rs2, RS2, "basic.add.rs2");
        chk(b_rd, RD, "basic.add.rd");
        chk(b_uses_rs1, 1, "basic.add.uses_rs1");
        chk(b_uses_rs2, 1, "basic.add.uses_rs2");

        set_inst(enc_i(12'h123, 3'b010, RS1, RD, 7'b0000011));
        chk(b_illegal, 0, "basic.lw.legal");
        chk(b_mem_read, 1, "basic.lw.mem_read");
        chk(b_mem_width, 3'b010, "basic.lw.mem_width");
        chk(b_wb_sel, `WB_MEM, "basic.lw.wb_sel");

        set_inst(enc_s(12'h123, 3'b010, RS1, RS2));
        chk(b_illegal, 0, "basic.sw.legal");
        chk(b_mem_write, 1, "basic.sw.mem_write");
        chk(b_uses_rs2, 1, "basic.sw.uses_rs2");
        chk(b_reg_write, 0, "basic.sw.reg_write");

        set_inst(enc_b(13'h0AA, 3'b000, RS1, RS2));
        chk(b_illegal, 0, "basic.beq.legal");
        chk(b_is_branch, 1, "basic.beq.is_branch");
        chk(b_uses_rs1, 1, "basic.beq.uses_rs1");
        chk(b_uses_rs2, 1, "basic.beq.uses_rs2");

        set_inst(32'h0010_0073); // EBREAK 始终合法
        chk(b_illegal, 0, "basic.ebreak.legal");
        chk(b_is_ebreak, 1, "basic.ebreak.is_ebreak");
        chk(b_is_sys_inst, 0, "basic.ebreak.is_sys_inst");
        chk(b_reg_write, 0, "basic.ebreak.reg_write");

        set_inst(enc_r(7'b0000001, 3'b000, RS1, RS2, RD)); // MUL
        chk(b_illegal, 1, "basic.mul.illegal");
        chk(b_is_md, 0, "basic.mul.is_md");
        chk(b_reg_write, 0, "basic.mul.reg_write");
        chk(b_uses_rs1, 0, "basic.mul.uses_rs1");
        chk(b_uses_rs2, 0, "basic.mul.uses_rs2");

        set_inst(enc_i(CSRA, 3'b001, RS1, RD, 7'b1110011)); // CSRRW
        chk(b_illegal, 1, "basic.csr.illegal");
        chk(b_csr_addr, CSRA, "basic.csr.csr_addr");
        chk(b_csr_op, `CSR_NOP, "basic.csr.csr_op");
        chk(b_csr_imm_en, 0, "basic.csr.csr_imm_en");
        chk(b_reg_write, 0, "basic.csr.reg_write");
        chk(b_is_sys_inst, 0, "basic.csr.is_sys_inst");

        set_inst(32'h0000_0073); // ECALL
        chk(b_illegal, 1, "basic.ecall.illegal");
        chk(b_is_ecall, 0, "basic.ecall.is_ecall");
        chk(b_is_sys_inst, 0, "basic.ecall.is_sys_inst");

        set_inst(32'h3020_0073); // MRET
        chk(b_illegal, 1, "basic.mret.illegal");
        chk(b_is_mret, 0, "basic.mret.is_mret");
        chk(b_is_sys_inst, 0, "basic.mret.is_sys_inst");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

// 用参数把 decoder 参数化，便于同一测试台验证两种使能组合。
module dec_case #(
    parameter integer M = 0,
    parameter integer CSR = 0
) (
    input  wire [31:0] inst,
    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [4:0]  rd,
    output wire        uses_rs1,
    output wire        uses_rs2,
    output wire [11:0] csr_addr,
    output wire [2:0]  imm_type,
    output wire [3:0]  alu_op,
    output wire        alu_src_a,
    output wire        alu_src_b,
    output wire        is_md,
    output wire [2:0]  md_op,
    output wire        is_branch,
    output wire [2:0]  branch_op,
    output wire        is_jal,
    output wire        is_jalr,
    output wire        mem_read,
    output wire        mem_write,
    output wire [2:0]  mem_width,
    output wire        reg_write,
    output wire [1:0]  wb_sel,
    output wire [1:0]  csr_op,
    output wire        csr_imm_en,
    output wire        is_ecall,
    output wire        is_ebreak,
    output wire        is_mret,
    output wire        is_sys_inst,
    output wire        illegal_inst
);
    decoder #(.ENABLE_M(M), .ENABLE_CSR(CSR)) u_dec (
        .inst(inst),
        .rs1(rs1), .rs2(rs2), .rd(rd),
        .uses_rs1(uses_rs1), .uses_rs2(uses_rs2), .csr_addr(csr_addr),
        .imm_type(imm_type), .alu_op(alu_op),
        .alu_src_a(alu_src_a), .alu_src_b(alu_src_b),
        .is_md(is_md), .md_op(md_op),
        .is_branch(is_branch), .branch_op(branch_op),
        .is_jal(is_jal), .is_jalr(is_jalr),
        .mem_read(mem_read), .mem_write(mem_write), .mem_width(mem_width),
        .reg_write(reg_write), .wb_sel(wb_sel),
        .csr_op(csr_op), .csr_imm_en(csr_imm_en),
        .is_ecall(is_ecall), .is_ebreak(is_ebreak), .is_mret(is_mret),
        .is_sys_inst(is_sys_inst), .illegal_inst(illegal_inst)
    );
endmodule

`default_nettype wire
