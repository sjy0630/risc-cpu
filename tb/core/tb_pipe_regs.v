// tb_pipe_regs.v - unit testbench for pipe_regs.v (if_id / id_ex / ex_mem / mem_wb).
// Source: docs/Interface.md (v2.3) §5.2. Owner: C.
`default_nettype none
`include "riscv_defines.vh"

module tb_pipe_regs;

    // ==================== 公共 ====================
    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;                       // 100 MHz

    integer errors = 0;
    integer checks = 0;

    task chk32(input [31:0] exp, input [31:0] got, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (exp !== got) begin
                errors = errors + 1;
                $display("  FAIL %0s : exp=%08h got=%08h", name, exp, got);
            end
        end
    endtask

    // 任意位宽的整体比较：两侧都零扩展到 256 bit
    task chkvec(input [255:0] exp, input [255:0] got, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (exp !== got) begin
                errors = errors + 1;
                $display("  FAIL %0s : exp=%h got=%h", name, exp, got);
            end
        end
    endtask

    // 复位保持 2 拍；返回时 rst_n 仍为 0，可在其后立即做复位态检查
    task reset_assert;
        begin
            @(negedge clk); rst_n = 1'b0;
            repeat (2) @(posedge clk);
            #1;
        end
    endtask

    reg [255:0] snap;

    // ==================== if_id_reg ====================
    reg         s_if_stall = 0, s_if_flush = 0, s_if_valid = 0;
    reg  [31:0] s_if_pc = 0, s_if_pc4 = 0, s_if_inst = 0, s_if_pred = 0;
    wire        if_id_valid;
    wire [31:0] if_id_pc, if_id_pc4, if_id_inst, if_id_pred;

    if_id_reg u_if_id (
        .clk(clk), .rst_n(rst_n),
        .stall_id(s_if_stall), .flush_id(s_if_flush),
        .in_valid(s_if_valid), .in_pc(s_if_pc), .in_pc_plus4(s_if_pc4),
        .in_inst(s_if_inst), .in_pred_next_pc(s_if_pred),
        .if_id_valid(if_id_valid), .if_id_pc(if_id_pc),
        .if_id_pc_plus4(if_id_pc4), .if_id_inst(if_id_inst),
        .if_id_pred_next_pc(if_id_pred)
    );

    wire [128:0] if_payload = {if_id_valid, if_id_pc, if_id_pc4, if_id_inst, if_id_pred};

    // ==================== id_ex_reg ====================
    reg         s_ie_stall = 0, s_ie_flush = 0, s_ie_valid = 0;
    reg  [31:0] s_ie_pred = 0, s_ie_pc = 0, s_ie_pc4 = 0;
    reg  [31:0] s_ie_rd1 = 0, s_ie_rd2 = 0, s_ie_imm = 0;
    reg  [4:0]  s_ie_rs1 = 0, s_ie_rs2 = 0, s_ie_rd = 0;
    reg  [11:0] s_ie_csra = 0;
    reg  [3:0]  s_ie_aluop = 0;
    reg         s_ie_srca = 0, s_ie_srcb = 0, s_ie_ismd = 0;
    reg  [2:0]  s_ie_mdop = 0;
    reg         s_ie_isbr = 0;
    reg  [2:0]  s_ie_brop = 0;
    reg         s_ie_isjal = 0, s_ie_isjalr = 0, s_ie_mread = 0, s_ie_mwrite = 0;
    reg  [2:0]  s_ie_mwidth = 0;
    reg  [1:0]  s_ie_csrop = 0;
    reg         s_ie_csrimm = 0, s_ie_ecall = 0, s_ie_ebreak = 0, s_ie_mret = 0, s_ie_sys = 0;
    reg         s_ie_rwe = 0;
    reg  [1:0]  s_ie_wbsel = 0;
    reg         s_ie_u1 = 0, s_ie_u2 = 0, s_ie_illegal = 0;

    wire        id_ex_valid;
    wire [31:0] id_ex_pred_next_pc, id_ex_pc, id_ex_pc_plus4;
    wire [31:0] id_ex_rdata1, id_ex_rdata2, id_ex_imm;
    wire [4:0]  id_ex_rs1, id_ex_rs2, id_ex_rd;
    wire [11:0] id_ex_csr_addr;
    wire [3:0]  id_ex_alu_op;
    wire        id_ex_alu_src_a, id_ex_alu_src_b, id_ex_is_md;
    wire [2:0]  id_ex_md_op;
    wire        id_ex_is_branch;
    wire [2:0]  id_ex_branch_op;
    wire        id_ex_is_jal, id_ex_is_jalr, id_ex_mem_read, id_ex_mem_write;
    wire [2:0]  id_ex_mem_width;
    wire [1:0]  id_ex_csr_op;
    wire        id_ex_csr_imm_en, id_ex_is_ecall, id_ex_is_ebreak, id_ex_is_mret;
    wire        id_ex_is_sys_inst, id_ex_reg_write;
    wire [1:0]  id_ex_wb_sel;
    wire        id_ex_uses_rs1, id_ex_uses_rs2, id_ex_illegal_inst;

    id_ex_reg u_id_ex (
        .clk(clk), .rst_n(rst_n),
        .stall_ex(s_ie_stall), .flush_ex(s_ie_flush), .in_valid(s_ie_valid),
        .in_pred_next_pc(s_ie_pred), .in_pc(s_ie_pc), .in_pc_plus4(s_ie_pc4),
        .in_rdata1(s_ie_rd1), .in_rdata2(s_ie_rd2), .in_imm(s_ie_imm),
        .in_rs1(s_ie_rs1), .in_rs2(s_ie_rs2), .in_rd(s_ie_rd),
        .in_csr_addr(s_ie_csra), .in_alu_op(s_ie_aluop),
        .in_alu_src_a(s_ie_srca), .in_alu_src_b(s_ie_srcb),
        .in_is_md(s_ie_ismd), .in_md_op(s_ie_mdop),
        .in_is_branch(s_ie_isbr), .in_branch_op(s_ie_brop),
        .in_is_jal(s_ie_isjal), .in_is_jalr(s_ie_isjalr),
        .in_mem_read(s_ie_mread), .in_mem_write(s_ie_mwrite),
        .in_mem_width(s_ie_mwidth), .in_csr_op(s_ie_csrop),
        .in_csr_imm_en(s_ie_csrimm),
        .in_is_ecall(s_ie_ecall), .in_is_ebreak(s_ie_ebreak), .in_is_mret(s_ie_mret),
        .in_is_sys_inst(s_ie_sys), .in_reg_write(s_ie_rwe), .in_wb_sel(s_ie_wbsel),
        .in_uses_rs1(s_ie_u1), .in_uses_rs2(s_ie_u2), .in_illegal_inst(s_ie_illegal),
        .id_ex_valid(id_ex_valid), .id_ex_pred_next_pc(id_ex_pred_next_pc),
        .id_ex_pc(id_ex_pc), .id_ex_pc_plus4(id_ex_pc_plus4),
        .id_ex_rdata1(id_ex_rdata1), .id_ex_rdata2(id_ex_rdata2), .id_ex_imm(id_ex_imm),
        .id_ex_rs1(id_ex_rs1), .id_ex_rs2(id_ex_rs2), .id_ex_rd(id_ex_rd),
        .id_ex_csr_addr(id_ex_csr_addr), .id_ex_alu_op(id_ex_alu_op),
        .id_ex_alu_src_a(id_ex_alu_src_a), .id_ex_alu_src_b(id_ex_alu_src_b),
        .id_ex_is_md(id_ex_is_md), .id_ex_md_op(id_ex_md_op),
        .id_ex_is_branch(id_ex_is_branch), .id_ex_branch_op(id_ex_branch_op),
        .id_ex_is_jal(id_ex_is_jal), .id_ex_is_jalr(id_ex_is_jalr),
        .id_ex_mem_read(id_ex_mem_read), .id_ex_mem_write(id_ex_mem_write),
        .id_ex_mem_width(id_ex_mem_width), .id_ex_csr_op(id_ex_csr_op),
        .id_ex_csr_imm_en(id_ex_csr_imm_en),
        .id_ex_is_ecall(id_ex_is_ecall), .id_ex_is_ebreak(id_ex_is_ebreak),
        .id_ex_is_mret(id_ex_is_mret), .id_ex_is_sys_inst(id_ex_is_sys_inst),
        .id_ex_reg_write(id_ex_reg_write), .id_ex_wb_sel(id_ex_wb_sel),
        .id_ex_uses_rs1(id_ex_uses_rs1), .id_ex_uses_rs2(id_ex_uses_rs2),
        .id_ex_illegal_inst(id_ex_illegal_inst)
    );

    wire [253:0] ie_payload = {
        id_ex_valid, id_ex_pred_next_pc, id_ex_pc, id_ex_pc_plus4,
        id_ex_rdata1, id_ex_rdata2, id_ex_imm,
        id_ex_rs1, id_ex_rs2, id_ex_rd, id_ex_csr_addr,
        id_ex_alu_op, id_ex_alu_src_a, id_ex_alu_src_b,
        id_ex_is_md, id_ex_md_op, id_ex_is_branch, id_ex_branch_op,
        id_ex_is_jal, id_ex_is_jalr, id_ex_mem_read, id_ex_mem_write,
        id_ex_mem_width, id_ex_csr_op, id_ex_csr_imm_en,
        id_ex_is_ecall, id_ex_is_ebreak, id_ex_is_mret, id_ex_is_sys_inst,
        id_ex_reg_write, id_ex_wb_sel, id_ex_uses_rs1, id_ex_uses_rs2,
        id_ex_illegal_inst
    };

    // ==================== ex_mem_reg ====================
    reg         s_em_flush = 0, s_em_valid = 0;
    reg  [31:0] s_em_pc = 0, s_em_alu = 0, s_em_store = 0, s_em_pc4 = 0, s_em_csr = 0;
    reg  [4:0]  s_em_rs2 = 0, s_em_rd = 0;
    reg         s_em_mre = 0, s_em_mwe = 0;
    reg  [2:0]  s_em_mwidth = 0;
    reg         s_em_rwe = 0;
    reg  [1:0]  s_em_wbsel = 0;
    reg         s_em_sys = 0;
    reg  [2:0]  s_em_stop = 0;

    wire        ex_mem_valid;
    wire [31:0] ex_mem_pc, ex_mem_alu_result, ex_mem_store_data, ex_mem_pc_plus4, ex_mem_csr_rdata;
    wire [4:0]  ex_mem_rs2, ex_mem_rd;
    wire        ex_mem_mem_read, ex_mem_mem_write;
    wire [2:0]  ex_mem_mem_width;
    wire        ex_mem_reg_write;
    wire [1:0]  ex_mem_wb_sel;
    wire        ex_mem_is_sys_inst;
    wire [2:0]  ex_mem_stop_reason;

    ex_mem_reg u_ex_mem (
        .clk(clk), .rst_n(rst_n), .flush_mem(s_em_flush),
        .in_valid(s_em_valid), .in_pc(s_em_pc), .in_alu_result(s_em_alu),
        .in_store_data(s_em_store), .in_pc_plus4(s_em_pc4), .in_csr_rdata(s_em_csr),
        .in_rs2(s_em_rs2), .in_rd(s_em_rd),
        .in_mem_read(s_em_mre), .in_mem_write(s_em_mwe), .in_mem_width(s_em_mwidth),
        .in_reg_write(s_em_rwe), .in_wb_sel(s_em_wbsel),
        .in_is_sys_inst(s_em_sys), .in_stop_reason(s_em_stop),
        .ex_mem_valid(ex_mem_valid), .ex_mem_pc(ex_mem_pc),
        .ex_mem_alu_result(ex_mem_alu_result), .ex_mem_store_data(ex_mem_store_data),
        .ex_mem_pc_plus4(ex_mem_pc_plus4), .ex_mem_csr_rdata(ex_mem_csr_rdata),
        .ex_mem_rs2(ex_mem_rs2), .ex_mem_rd(ex_mem_rd),
        .ex_mem_mem_read(ex_mem_mem_read), .ex_mem_mem_write(ex_mem_mem_write),
        .ex_mem_mem_width(ex_mem_mem_width), .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_wb_sel(ex_mem_wb_sel), .ex_mem_is_sys_inst(ex_mem_is_sys_inst),
        .ex_mem_stop_reason(ex_mem_stop_reason)
    );

    wire [182:0] em_payload = {
        ex_mem_valid, ex_mem_pc, ex_mem_alu_result, ex_mem_store_data,
        ex_mem_pc_plus4, ex_mem_csr_rdata, ex_mem_rs2, ex_mem_rd,
        ex_mem_mem_read, ex_mem_mem_write, ex_mem_mem_width,
        ex_mem_reg_write, ex_mem_wb_sel, ex_mem_is_sys_inst, ex_mem_stop_reason
    };

    // ==================== mem_wb_reg ====================
    reg         s_mw_valid = 0;
    reg  [31:0] s_mw_pc = 0, s_mw_alu = 0, s_mw_ld = 0, s_mw_pc4 = 0, s_mw_csr = 0;
    reg  [4:0]  s_mw_rd = 0;
    reg         s_mw_rwe = 0;
    reg  [1:0]  s_mw_wbsel = 0;
    reg         s_mw_sys = 0;
    reg  [2:0]  s_mw_stop = 0;

    wire        mem_wb_valid;
    wire [31:0] mem_wb_pc, mem_wb_alu_result, mem_wb_load_data, mem_wb_pc_plus4, mem_wb_csr_rdata;
    wire [4:0]  mem_wb_rd;
    wire        mem_wb_reg_write;
    wire [1:0]  mem_wb_wb_sel;
    wire        mem_wb_is_sys_inst;
    wire [2:0]  mem_wb_stop_reason;

    mem_wb_reg u_mem_wb (
        .clk(clk), .rst_n(rst_n),
        .in_valid(s_mw_valid), .in_pc(s_mw_pc), .in_alu_result(s_mw_alu),
        .in_load_data(s_mw_ld), .in_pc_plus4(s_mw_pc4), .in_csr_rdata(s_mw_csr),
        .in_rd(s_mw_rd), .in_reg_write(s_mw_rwe), .in_wb_sel(s_mw_wbsel),
        .in_is_sys_inst(s_mw_sys), .in_stop_reason(s_mw_stop),
        .mem_wb_valid(mem_wb_valid), .mem_wb_pc(mem_wb_pc),
        .mem_wb_alu_result(mem_wb_alu_result), .mem_wb_load_data(mem_wb_load_data),
        .mem_wb_pc_plus4(mem_wb_pc_plus4), .mem_wb_csr_rdata(mem_wb_csr_rdata),
        .mem_wb_rd(mem_wb_rd), .mem_wb_reg_write(mem_wb_reg_write),
        .mem_wb_wb_sel(mem_wb_wb_sel), .mem_wb_is_sys_inst(mem_wb_is_sys_inst),
        .mem_wb_stop_reason(mem_wb_stop_reason)
    );

    wire [172:0] mw_payload = {
        mem_wb_valid, mem_wb_pc, mem_wb_alu_result, mem_wb_load_data,
        mem_wb_pc_plus4, mem_wb_csr_rdata, mem_wb_rd,
        mem_wb_reg_write, mem_wb_wb_sel, mem_wb_is_sys_inst, mem_wb_stop_reason
    };

    // ==================== 主激励 ====================
    initial begin
        #20000;
        $display("TB TIMEOUT");             // 看门狗
        $fatal;
    end

    initial begin
        // ---------------------------------------------------------------
        // 1. if_id_reg
        // ---------------------------------------------------------------
        $display("[1] if_id_reg");
        reset_assert;
        chk32(32'h0,        if_id_valid, "if.reset.valid");
        chk32(32'h0,        if_id_pc,    "if.reset.pc");
        chk32(32'h0,        if_id_pc4,   "if.reset.pc4");
        chk32(`INST_NOP,    if_id_inst,  "if.reset.inst_nop");
        chk32(32'h0,        if_id_pred,  "if.reset.pred");

        // 正常捕获
        @(negedge clk); rst_n = 1'b1;
        s_if_valid = 1'b1; s_if_pc = 32'h0000_0100; s_if_pc4 = 32'h0000_0104;
        s_if_inst  = 32'h00A0_0093; s_if_pred = 32'h0000_0104;
        @(posedge clk); #1;
        chk32(32'h1,         if_id_valid, "if.load.valid");
        chk32(32'h0000_0100, if_id_pc,    "if.load.pc");
        chk32(32'h0000_0104, if_id_pc4,   "if.load.pc4");
        chk32(32'h00A0_0093, if_id_inst,  "if.load.inst");
        chk32(32'h0000_0104, if_id_pred,  "if.load.pred");

        // stall 保持：输入同时全改，连续 2 拍不许变
        snap = if_payload;
        @(negedge clk); s_if_stall = 1'b1;
        s_if_pc = 32'hDEAD_0000; s_if_inst = 32'hFFFF_FFFF;
        s_if_valid = 1'b0;       s_if_pred = 32'hDEAD_0004;
        @(posedge clk); #1;
        chkvec(snap, if_payload, "if.stall.hold1");
        @(posedge clk); #1;
        chkvec(snap, if_payload, "if.stall.hold2");

        // flush 优先于 stall（同一拍同时为 1）
        @(negedge clk); s_if_flush = 1'b1;          // stall 仍为 1
        @(posedge clk); #1;
        chk32(32'h0,     if_id_valid, "if.flush.valid");
        chk32(`INST_NOP, if_id_inst,  "if.flush.inst_nop");
        chk32(32'h0,     if_id_pc,    "if.flush.pc");

        // 气泡：valid=0，但载荷照常锁存
        @(negedge clk); s_if_flush = 1'b0; s_if_stall = 1'b0;
        s_if_valid = 1'b0; s_if_pc = 32'h0000_0200; s_if_pc4 = 32'h0000_0204;
        s_if_inst  = `INST_NOP; s_if_pred = 32'h0000_0204;
        @(posedge clk); #1;
        chk32(32'h0,         if_id_valid, "if.bubble.valid");
        chk32(32'h0000_0200, if_id_pc,    "if.bubble.pc");
        chk32(32'h0000_0204, if_id_pc4,   "if.bubble.pc4");

        // ---------------------------------------------------------------
        // 2. id_ex_reg
        // ---------------------------------------------------------------
        $display("[2] id_ex_reg");
        reset_assert;
        chkvec(256'h0, ie_payload, "ie.reset.all_zero");

        // 全字段互异；所有单比特一律给 1（漏赋值才会暴露）
        @(negedge clk); rst_n = 1'b1;
        s_ie_valid = 1'b1;
        s_ie_pred  = 32'hA1A1_A1A1;  s_ie_pc   = 32'hA2A2_A2A2;
        s_ie_pc4   = 32'hA3A3_A3A3;  s_ie_rd1  = 32'hA4A4_A4A4;
        s_ie_rd2   = 32'hA5A5_A5A5;  s_ie_imm  = 32'hA6A6_A6A6;
        s_ie_rs1   = 5'h15;          s_ie_rs2  = 5'h0A;
        s_ie_rd    = 5'h1E;          s_ie_csra = 12'hABC;
        s_ie_aluop = 4'h9;           s_ie_mdop = 3'h5;
        s_ie_brop  = 3'h6;           s_ie_mwidth = 3'h2;
        s_ie_csrop = 2'h3;           s_ie_wbsel  = 2'h2;
        s_ie_srca = 1; s_ie_srcb = 1; s_ie_ismd = 1; s_ie_isbr = 1;
        s_ie_isjal = 1; s_ie_isjalr = 1; s_ie_mread = 1; s_ie_mwrite = 1;
        s_ie_csrimm = 1; s_ie_ecall = 1; s_ie_ebreak = 1; s_ie_mret = 1;
        s_ie_sys = 1; s_ie_rwe = 1; s_ie_u1 = 1; s_ie_u2 = 1; s_ie_illegal = 1;
        @(posedge clk); #1;

        chk32(32'hA1A1_A1A1, id_ex_pred_next_pc, "ie.pred_next_pc");
        chk32(32'hA2A2_A2A2, id_ex_pc,            "ie.pc");
        chk32(32'hA3A3_A3A3, id_ex_pc_plus4,      "ie.pc_plus4");
        chk32(32'hA4A4_A4A4, id_ex_rdata1,        "ie.rdata1");
        chk32(32'hA5A5_A5A5, id_ex_rdata2,        "ie.rdata2");
        chk32(32'hA6A6_A6A6, id_ex_imm,           "ie.imm");
        chk32(32'h0000_0015, id_ex_rs1,           "ie.rs1");
        chk32(32'h0000_000A, id_ex_rs2,           "ie.rs2");
        chk32(32'h0000_001E, id_ex_rd,            "ie.rd");
        chk32(32'h0000_0ABC, id_ex_csr_addr,      "ie.csr_addr");
        chk32(32'h9,         id_ex_alu_op,        "ie.alu_op");
        chk32(32'h1,         id_ex_alu_src_a,     "ie.alu_src_a");
        chk32(32'h1,         id_ex_alu_src_b,     "ie.alu_src_b");
        chk32(32'h1,         id_ex_is_md,         "ie.is_md");
        chk32(32'h5,         id_ex_md_op,         "ie.md_op");
        chk32(32'h1,         id_ex_is_branch,     "ie.is_branch");
        chk32(32'h6,         id_ex_branch_op,     "ie.branch_op");
        chk32(32'h1,         id_ex_is_jal,        "ie.is_jal");
        chk32(32'h1,         id_ex_is_jalr,       "ie.is_jalr");
        chk32(32'h1,         id_ex_mem_read,      "ie.mem_read");
        chk32(32'h1,         id_ex_mem_write,     "ie.mem_write");
        chk32(32'h2,         id_ex_mem_width,     "ie.mem_width");
        chk32(32'h3,         id_ex_csr_op,        "ie.csr_op");
        chk32(32'h1,         id_ex_csr_imm_en,    "ie.csr_imm_en");
        chk32(32'h1,         id_ex_is_ecall,      "ie.is_ecall");
        chk32(32'h1,         id_ex_is_ebreak,     "ie.is_ebreak");
        chk32(32'h1,         id_ex_is_mret,       "ie.is_mret");
        chk32(32'h1,         id_ex_is_sys_inst,   "ie.is_sys_inst");
        chk32(32'h1,         id_ex_reg_write,     "ie.reg_write");
        chk32(32'h2,         id_ex_wb_sel,        "ie.wb_sel");
        chk32(32'h1,         id_ex_uses_rs1,      "ie.uses_rs1");
        chk32(32'h1,         id_ex_uses_rs2,      "ie.uses_rs2");
        chk32(32'h1,         id_ex_illegal_inst,  "ie.illegal_inst");
        chk32(32'h1,         id_ex_valid,         "ie.valid");

        // stall 保持
        snap = ie_payload;
        @(negedge clk); s_ie_stall = 1'b1;
        s_ie_pc = 32'hBEEF_0000; s_ie_rd = 5'h07;
        @(posedge clk); #1;
        chkvec(snap, ie_payload, "ie.stall.hold");

        // flush 优先于 stall
        @(negedge clk); s_ie_flush = 1'b1;          // stall 仍为 1
        @(posedge clk); #1;
        chkvec(256'h0, ie_payload, "ie.flush.priority");

        // ---------------------------------------------------------------
        // 3. ex_mem_reg
        // ---------------------------------------------------------------
        $display("[3] ex_mem_reg");
        reset_assert;
        chkvec(256'h0, em_payload, "em.reset.all_zero");

        // 正常透传（stop_reason = NONE，三条使能都保持 1）
        @(negedge clk); rst_n = 1'b1;
        s_em_valid = 1'b1;  s_em_stop = `STOP_NONE;
        s_em_pc    = 32'hC1C1_C1C1;  s_em_alu   = 32'hC2C2_C2C2;
        s_em_store = 32'hC3C3_C3C3;  s_em_pc4   = 32'hC4C4_C4C4;
        s_em_csr   = 32'hC5C5_C5C5;  s_em_rs2   = 5'h0B;
        s_em_rd    = 5'h1D;          s_em_mwidth = 3'h3;
        s_em_mre = 1; s_em_mwe = 1; s_em_rwe = 1; s_em_sys = 1; s_em_wbsel = 2'h1;
        @(posedge clk); #1;
        chk32(32'h1,         ex_mem_valid,       "em.load.valid");
        chk32(32'hC1C1_C1C1, ex_mem_pc,          "em.load.pc");
        chk32(32'hC2C2_C2C2, ex_mem_alu_result,  "em.load.alu_result");
        chk32(32'hC3C3_C3C3, ex_mem_store_data,  "em.load.store_data");
        chk32(32'hC4C4_C4C4, ex_mem_pc_plus4,    "em.load.pc_plus4");
        chk32(32'hC5C5_C5C5, ex_mem_csr_rdata,   "em.load.csr_rdata");
        chk32(32'h0000_000B, ex_mem_rs2,         "em.load.rs2");
        chk32(32'h0000_001D, ex_mem_rd,          "em.load.rd");
        chk32(32'h1,         ex_mem_mem_read,    "em.load.mem_read");
        chk32(32'h1,         ex_mem_mem_write,   "em.load.mem_write");
        chk32(32'h3,         ex_mem_mem_width,   "em.load.mem_width");
        chk32(32'h1,         ex_mem_reg_write,   "em.load.reg_write");
        chk32(32'h1,         ex_mem_wb_sel,      "em.load.wb_sel");
        chk32(32'h1,         ex_mem_is_sys_inst, "em.load.is_sys_inst");
        chk32(32'h0,         ex_mem_stop_reason, "em.load.stop_reason");

        // flush_mem：插气泡
        @(negedge clk); s_em_flush = 1'b1;
        @(posedge clk); #1;
        chk32(32'h0, ex_mem_valid, "em.flush.valid");
        chkvec(256'h0, {ex_mem_valid, ex_mem_pc, ex_mem_alu_result, ex_mem_store_data,
                        ex_mem_pc_plus4, ex_mem_csr_rdata, ex_mem_rs2, ex_mem_rd,
                        ex_mem_mem_read, ex_mem_mem_write, ex_mem_mem_width,
                        ex_mem_reg_write, ex_mem_wb_sel, ex_mem_is_sys_inst,
                        ex_mem_stop_reason}, "em.flush.payload");

        // 停机标记：valid 保持 1、原因与 PC 下传，三条写使能全部清零
        @(negedge clk);
        s_em_flush = 1'b0;
        s_em_valid = 1'b1;  s_em_stop = `STOP_EBREAK;
        s_em_pc    = 32'h0000_0300;
        s_em_mre = 1; s_em_mwe = 1; s_em_rwe = 1;
        @(posedge clk); #1;
        chk32(32'h1,           ex_mem_valid,       "em.stop.valid_keep");
        chk32(`STOP_EBREAK,    ex_mem_stop_reason, "em.stop.reason");
        chk32(32'h0000_0300,   ex_mem_pc,          "em.stop.pc");
        chk32(32'h0,           ex_mem_reg_write,   "em.stop.reg_we_clr");
        chk32(32'h0,           ex_mem_mem_write,   "em.stop.mem_we_clr");
        chk32(32'h0,           ex_mem_mem_read,    "em.stop.mem_re_clr");

        // 另一种停机原因同样被屏蔽（证明不是写死成 EBREAK）
        @(negedge clk);
        s_em_stop = `STOP_ILLEGAL;
        s_em_mre = 1; s_em_mwe = 1; s_em_rwe = 1;
        @(posedge clk); #1;
        chk32(32'h1,           ex_mem_valid,       "em.illegal.valid_keep");
        chk32(`STOP_ILLEGAL,   ex_mem_stop_reason, "em.illegal.reason");
        chk32(32'h0,           ex_mem_reg_write,   "em.illegal.reg_we_clr");
        chk32(32'h0,           ex_mem_mem_write,   "em.illegal.mem_we_clr");

        // ---------------------------------------------------------------
        // 4. mem_wb_reg
        // ---------------------------------------------------------------
        $display("[4] mem_wb_reg");
        reset_assert;
        chkvec(256'h0, mw_payload, "mw.reset.all_zero");

        // 正常透传
        @(negedge clk); rst_n = 1'b1;
        s_mw_valid = 1'b1;  s_mw_stop = `STOP_NONE;
        s_mw_pc    = 32'hD1D1_D1D1;  s_mw_alu = 32'hD2D2_D2D2;
        s_mw_ld    = 32'hD3D3_D3D3;  s_mw_pc4 = 32'hD4D4_D4D4;
        s_mw_csr   = 32'hD5D5_D5D5;  s_mw_rd  = 5'h1B;
        s_mw_rwe = 1; s_mw_sys = 1; s_mw_wbsel = 2'h3;
        @(posedge clk); #1;
        chk32(32'h1,         mem_wb_valid,      "mw.load.valid");
        chk32(32'hD1D1_D1D1, mem_wb_pc,         "mw.load.pc");
        chk32(32'hD2D2_D2D2, mem_wb_alu_result, "mw.load.alu_result");
        chk32(32'hD3D3_D3D3, mem_wb_load_data,  "mw.load.load_data");
        chk32(32'hD4D4_D4D4, mem_wb_pc_plus4,   "mw.load.pc_plus4");
        chk32(32'hD5D5_D5D5, mem_wb_csr_rdata,  "mw.load.csr_rdata");
        chk32(32'h0000_001B, mem_wb_rd,         "mw.load.rd");
        chk32(32'h1,         mem_wb_reg_write,  "mw.load.reg_write");
        chk32(32'h3,         mem_wb_wb_sel,     "mw.load.wb_sel");
        chk32(32'h1,         mem_wb_is_sys_inst,"mw.load.is_sys_inst");
        chk32(32'h0,         mem_wb_stop_reason,"mw.load.stop_reason");

        // 停机标记穿透：纯搬运，不清写使能（清使能由 ex_mem 完成）
        @(negedge clk);
        s_mw_valid = 1'b1; s_mw_stop = `STOP_EBREAK;
        s_mw_pc    = 32'h0000_0400; s_mw_rwe = 1'b1;
        @(posedge clk); #1;
        chk32(32'h1,         mem_wb_valid,       "mw.stop.valid_keep");
        chk32(`STOP_EBREAK,  mem_wb_stop_reason, "mw.stop.reason");
        chk32(32'h1,         mem_wb_reg_write,   "mw.stop.reg_we_passthru");
        chk32(32'h0000_0400, mem_wb_pc,          "mw.stop.pc");

        // 真实链路：ex_mem 已把 reg_write 清 0，mem_wb 忠实搬运 0
        @(negedge clk);
        s_mw_valid = 1'b1; s_mw_stop = `STOP_EBREAK; s_mw_rwe = 1'b0;
        @(posedge clk); #1;
        chk32(32'h1,         mem_wb_valid,     "mw.stop2.valid_keep");
        chk32(32'h0,         mem_wb_reg_write, "mw.stop2.reg_we_zero");

        // ---------------------------------------------------------------
        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire