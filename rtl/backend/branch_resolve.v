// branch_resolve.v - 分支比较、跳转目标计算、对齐检查与重定向生成（纯组合）。
// Source: docs/Interface.md (v2.3) §4.2. Owner: B.
// 防组合环约定：ex_actual_taken / ex_actual_target / ex_target_misaligned 只由
// ex_valid 与指令、操作数决定，严禁依赖 ex_fire；其余三个输出由 ex_fire 门控。
`default_nettype none
`include "riscv_defines.vh"

module branch_resolve (
    input  wire        ex_valid,             // EX 阶段指令有效标志
    input  wire        ex_fire,              // EX 正常结算使能（已排除 ex_stop 与 ex_md_wait）
    input  wire [31:0] ex_pc,                // EX 阶段当前指令 PC
    input  wire [31:0] ex_pc_plus4,          // EX 阶段当前指令 PC + 4
    input  wire [31:0] ex_imm,               // 符号扩展后的偏移立即数
    input  wire [31:0] ex_rs1_fwd,           // 前递后的 rs1 值（分支比较与 jalr 基址）
    input  wire [31:0] ex_rs2_fwd,           // 前递后的 rs2 值（条件分支比较）
    input  wire        ex_is_branch,         // 条件分支指令标志
    input  wire [2:0]  ex_branch_op,         // 分支比较类型 (funct3)
    input  wire        ex_is_jal,            // jal 指令标志
    input  wire        ex_is_jalr,           // jalr 指令标志
    input  wire        ex_is_ecall,          // ecall 指令标志
    input  wire        ex_is_mret,           // mret 指令标志
    input  wire [31:0] csr_mtvec,            // 来自 csr_file 的异常入口地址
    input  wire [31:0] csr_mepc,             // 来自 csr_file 的异常返回地址
    input  wire [31:0] ex_pred_next_pc,      // IF 阶段预测的下一条指令地址
    // 以下 3 个输出严禁依赖 ex_fire（仅用 ex_valid 门控），防止与 ex_stop 构成组合环
    output wire        ex_actual_taken,      // 分支/跳转是否实际发生跳转
    output wire [31:0] ex_actual_target,     // 候选跳转目标（条件分支未跳时仍输出 PC+imm；JALR 已清 bit 0）
    output wire        ex_target_misaligned, // 实际发生跳转且目标未 4 字节对齐 (IALIGN=32)
    // 以下 3 个输出由 ex_fire 门控
    output wire        ex_bpu_update_en,     // ex_fire && (ex_is_branch || ex_is_jal || ex_is_jalr)
    output wire        ex_redirect_en,       // ex_fire 时预测失误，或执行 ecall/mret
    output wire [31:0] ex_redirect_pc        // 送往 pc_bpu 的正确下一条指令地址
);

    // 三类控制流指令的目标地址。B/J 型已在 imm_gen 中符号扩展。
    wire [31:0] pc_plus_imm = ex_pc + ex_imm;                 // 条件分支 / JAL
    wire [31:0] jalr_target = (ex_rs1_fwd + ex_imm) & 32'hFFFF_FFFE; // JALR 清 bit 0

    // 6 种条件分支比较；funct3 = 010/011 为保留编码，按不跳处理。
    reg branch_cond;
    always @* begin
        case (ex_branch_op)
            3'b000:  branch_cond = (ex_rs1_fwd == ex_rs2_fwd);                       // BEQ
            3'b001:  branch_cond = (ex_rs1_fwd != ex_rs2_fwd);                       // BNE
            3'b100:  branch_cond = ($signed(ex_rs1_fwd) <  $signed(ex_rs2_fwd));     // BLT
            3'b101:  branch_cond = ($signed(ex_rs1_fwd) >= $signed(ex_rs2_fwd));     // BGE
            3'b110:  branch_cond = (ex_rs1_fwd <  ex_rs2_fwd);                       // BLTU
            3'b111:  branch_cond = (ex_rs1_fwd >= ex_rs2_fwd);                       // BGEU
            default: branch_cond = 1'b0;
        endcase
    end

    wire branch_taken = ex_is_branch && branch_cond;
    wire any_taken    = branch_taken || ex_is_jal || ex_is_jalr || ex_is_ecall || ex_is_mret;

    assign ex_actual_taken = ex_valid && any_taken;

    // 目标选择与指令类别绑定；未发生跳转时条件分支仍输出 PC+imm，供 BPU 更新使用。
    assign ex_actual_target = ex_is_ecall ? csr_mtvec   :
                              ex_is_mret  ? csr_mepc    :
                              ex_is_jalr  ? jalr_target :
                              ex_is_jal   ? pc_plus_imm :
                                            pc_plus_imm;

    // 未实现 C 扩展：所有实际跳转目标必须 4 字节对齐；JALR 已清 bit 0，故检查 bit 1。
    assign ex_target_misaligned = ex_valid && any_taken && (ex_actual_target[1:0] != 2'b00);

    // 真实下一 PC：实际跳转取目标地址，否则顺序执行 PC+4。
    wire [31:0] actual_next_pc = ex_actual_taken ? ex_actual_target : ex_pc_plus4;
    wire        pred_mismatch  = (actual_next_pc != ex_pred_next_pc);

    // BPU 只在真实控制流指令结算后更新；ECALL/MRET 不更新预测器。
    assign ex_bpu_update_en = ex_fire && (ex_is_branch || ex_is_jal || ex_is_jalr);

    // 预测失误或系统异常跳转都需要重定向；ex_fire 已排除停机与乘除等待。
    assign ex_redirect_en = ex_fire && (pred_mismatch || ex_is_ecall || ex_is_mret);
    assign ex_redirect_pc = actual_next_pc;

endmodule

`default_nettype wire
