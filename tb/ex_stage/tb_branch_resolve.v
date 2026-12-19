// tb_branch_resolve.v - unit testbench for rtl/backend/branch_resolve.v.
// Source: docs/Interface.md (v2.3) §4.2. Owner: B.
// 覆盖：6 种条件分支、JAL/JALR、ECALL/MRET、预测命中/失误、对齐检测、ex_fire 隔离。
`default_nettype none
`include "riscv_defines.vh"

module tb_branch_resolve;

    reg         ex_valid;
    reg         ex_fire;
    reg  [31:0] ex_pc;
    reg  [31:0] ex_pc_plus4;
    reg  [31:0] ex_imm;
    reg  [31:0] ex_rs1_fwd;
    reg  [31:0] ex_rs2_fwd;
    reg         ex_is_branch;
    reg  [2:0]  ex_branch_op;
    reg         ex_is_jal;
    reg         ex_is_jalr;
    reg         ex_is_ecall;
    reg         ex_is_mret;
    reg  [31:0] csr_mtvec;
    reg  [31:0] csr_mepc;
    reg  [31:0] ex_pred_next_pc;

    wire        ex_actual_taken;
    wire [31:0] ex_actual_target;
    wire        ex_target_misaligned;
    wire        ex_bpu_update_en;
    wire        ex_redirect_en;
    wire [31:0] ex_redirect_pc;

    integer errors = 0;
    integer checks = 0;

    branch_resolve dut (
        .ex_valid(ex_valid),
        .ex_fire(ex_fire),
        .ex_pc(ex_pc),
        .ex_pc_plus4(ex_pc_plus4),
        .ex_imm(ex_imm),
        .ex_rs1_fwd(ex_rs1_fwd),
        .ex_rs2_fwd(ex_rs2_fwd),
        .ex_is_branch(ex_is_branch),
        .ex_branch_op(ex_branch_op),
        .ex_is_jal(ex_is_jal),
        .ex_is_jalr(ex_is_jalr),
        .ex_is_ecall(ex_is_ecall),
        .ex_is_mret(ex_is_mret),
        .csr_mtvec(csr_mtvec),
        .csr_mepc(csr_mepc),
        .ex_pred_next_pc(ex_pred_next_pc),
        .ex_actual_taken(ex_actual_taken),
        .ex_actual_target(ex_actual_target),
        .ex_target_misaligned(ex_target_misaligned),
        .ex_bpu_update_en(ex_bpu_update_en),
        .ex_redirect_en(ex_redirect_en),
        .ex_redirect_pc(ex_redirect_pc)
    );

    // 每个用例先回到“无控制流指令”的基准状态。
    task base;
        begin
            ex_valid       = 1'b1;
            ex_fire        = 1'b1;
            ex_pc          = 32'h0000_1000;
            ex_pc_plus4    = 32'h0000_1004;
            ex_imm         = 32'd0;
            ex_rs1_fwd     = 32'd0;
            ex_rs2_fwd     = 32'd0;
            ex_is_branch   = 1'b0;
            ex_branch_op   = 3'd0;
            ex_is_jal      = 1'b0;
            ex_is_jalr     = 1'b0;
            ex_is_ecall    = 1'b0;
            ex_is_mret     = 1'b0;
            csr_mtvec      = 32'h8000_0000;
            csr_mepc       = 32'h2000_0004;
            ex_pred_next_pc = 32'h0000_1004;
            #1;
        end
    endtask

    task expect_result(input taken, input [31:0] target, input misal,
                input bpu, input redir, input [31:0] redir_pc,
                input [8*28-1:0] name);
        begin
            #1;   // 等待组合逻辑稳定
            checks = checks + 1;
            if ((ex_actual_taken !== taken) || (ex_actual_target !== target) ||
                (ex_target_misaligned !== misal) || (ex_bpu_update_en !== bpu) ||
                (ex_redirect_en !== redir) || (ex_redirect_pc !== redir_pc)) begin
                errors = errors + 1;
                $display("  FAIL %0s: taken=%b target=%08h mis=%b bpu=%b redir=%b rpc=%08h",
                         name, ex_actual_taken, ex_actual_target,
                         ex_target_misaligned, ex_bpu_update_en,
                         ex_redirect_en, ex_redirect_pc);
            end
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        $display("[1] 无控制流指令 / 预测失误恢复");
        base;
        expect_result(0, 32'h0000_1000, 0, 0, 0, 32'h0000_1004, "simple.pc4");
        base; ex_pred_next_pc = 32'h0000_5555;
        expect_result(0, 32'h0000_1000, 0, 0, 1, 32'h0000_1004, "pred.false_hit");

        $display("[2] BEQ / BNE");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd5; ex_rs2_fwd = 32'd5; ex_imm = 32'h20;
        expect_result(1, 32'h0000_1020, 0, 1, 1, 32'h0000_1020, "beq.taken");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd5; ex_rs2_fwd = 32'd6; ex_imm = 32'h20;
        expect_result(0, 32'h0000_1020, 0, 1, 0, 32'h0000_1004, "beq.not_taken");
        base; ex_is_branch = 1; ex_branch_op = 3'b001;
        ex_rs1_fwd = 32'd1; ex_rs2_fwd = 32'd2; ex_imm = 32'hFFFF_FFF8;
        expect_result(1, 32'h0000_0FF8, 0, 1, 1, 32'h0000_0FF8, "bne.neg_imm");
        base; ex_is_branch = 1; ex_branch_op = 3'b001;
        ex_rs1_fwd = 32'd7; ex_rs2_fwd = 32'd7;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "bne.equal");

        $display("[3] BLT / BGE (signed)");
        base; ex_is_branch = 1; ex_branch_op = 3'b100;
        ex_rs1_fwd = 32'hFFFF_FFFF; ex_rs2_fwd = 32'd0;
        expect_result(1, 32'h0000_1000, 0, 1, 1, 32'h0000_1000, "blt.neg_lt_zero");
        base; ex_is_branch = 1; ex_branch_op = 3'b100;
        ex_rs1_fwd = 32'd0; ex_rs2_fwd = 32'hFFFF_FFFF;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "blt.zero_ge_neg");
        base; ex_is_branch = 1; ex_branch_op = 3'b101;
        ex_rs1_fwd = 32'd0; ex_rs2_fwd = 32'hFFFF_FFFF;
        expect_result(1, 32'h0000_1000, 0, 1, 1, 32'h0000_1000, "bge.zero_ge_neg");
        base; ex_is_branch = 1; ex_branch_op = 3'b101;
        ex_rs1_fwd = 32'h8000_0000; ex_rs2_fwd = 32'h7FFF_FFFF;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "bge.min_lt_max");

        $display("[4] BLTU / BGEU (unsigned)");
        base; ex_is_branch = 1; ex_branch_op = 3'b110;
        ex_rs1_fwd = 32'hFFFF_FFFF; ex_rs2_fwd = 32'd0;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "bltu.max_ge_zero");
        base; ex_is_branch = 1; ex_branch_op = 3'b111;
        ex_rs1_fwd = 32'd0; ex_rs2_fwd = 32'hFFFF_FFFF;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "bgeu.zero_lt_max");
        base; ex_is_branch = 1; ex_branch_op = 3'b110;
        ex_rs1_fwd = 32'd0; ex_rs2_fwd = 32'hFFFF_FFFF;
        expect_result(1, 32'h0000_1000, 0, 1, 1, 32'h0000_1000, "bltu.zero_lt_max");

        $display("[5] 预测命中");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd3; ex_rs2_fwd = 32'd3; ex_imm = 32'h20;
        ex_pred_next_pc = 32'h0000_1020;
        expect_result(1, 32'h0000_1020, 0, 1, 0, 32'h0000_1020, "beq.pred_hit");

        $display("[6] JAL");
        base; ex_is_jal = 1; ex_imm = 32'h100;
        expect_result(1, 32'h0000_1100, 0, 1, 1, 32'h0000_1100, "jal.forward");
        base; ex_is_jal = 1; ex_imm = 32'hFFFF_F000;
        expect_result(1, 32'h0000_0000, 0, 1, 1, 32'h0000_0000, "jal.neg_imm");
        base; ex_is_jal = 1; ex_imm = 32'h100; ex_pred_next_pc = 32'h0000_1100;
        expect_result(1, 32'h0000_1100, 0, 1, 0, 32'h0000_1100, "jal.pred_hit");

        $display("[7] JALR 与 bit0 清零");
        base; ex_is_jalr = 1; ex_rs1_fwd = 32'h0000_2001; ex_imm = 32'd4;
        expect_result(1, 32'h0000_2004, 0, 1, 1, 32'h0000_2004, "jalr.clear_bit0");
        base; ex_is_jalr = 1; ex_rs1_fwd = 32'h0000_2005; ex_imm = 32'd0;
        expect_result(1, 32'h0000_2004, 0, 1, 1, 32'h0000_2004, "jalr.odd_base");
        base; ex_is_jalr = 1; ex_rs1_fwd = 32'h0000_2002; ex_imm = 32'd0;
        expect_result(1, 32'h0000_2002, 1, 1, 1, 32'h0000_2002, "jalr.misaligned");

        $display("[8] ECALL / MRET");
        base; ex_is_ecall = 1; csr_mtvec = 32'h8000_0010;
        expect_result(1, 32'h8000_0010, 0, 0, 1, 32'h8000_0010, "ecall.redirect");
        base; ex_is_ecall = 1; csr_mtvec = 32'h8000_0010;
        ex_pred_next_pc = 32'h8000_0010;
        expect_result(1, 32'h8000_0010, 0, 0, 1, 32'h8000_0010, "ecall.always_redirect");
        base; ex_is_mret = 1; csr_mepc = 32'h2000_0004;
        expect_result(1, 32'h2000_0004, 0, 0, 1, 32'h2000_0004, "mret.redirect");

        $display("[9] 目标非对齐检测");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd1; ex_rs2_fwd = 32'd1; ex_imm = 32'h2;
        expect_result(1, 32'h0000_1002, 1, 1, 1, 32'h0000_1002, "branch.misaligned");

        $display("[10] 保留分支编码");
        base; ex_is_branch = 1; ex_branch_op = 3'b010;
        ex_rs1_fwd = 32'd1; ex_rs2_fwd = 32'd1;
        expect_result(0, 32'h0000_1000, 0, 1, 0, 32'h0000_1004, "branch.reserved_010");

        $display("[11] ex_fire = 0 时防环隔离");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd2; ex_rs2_fwd = 32'd2; ex_imm = 32'h20;
        ex_fire = 1'b0;
        expect_result(1, 32'h0000_1020, 0, 0, 0, 32'h0000_1020, "ex_fire0.actual_kept");

        $display("[12] ex_valid = 0");
        base; ex_is_branch = 1; ex_branch_op = 3'b000;
        ex_rs1_fwd = 32'd2; ex_rs2_fwd = 32'd2; ex_imm = 32'h20;
        ex_valid = 1'b0; ex_fire = 1'b0;
        expect_result(0, 32'h0000_1020, 0, 0, 0, 32'h0000_1004, "invalid.no_control");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
