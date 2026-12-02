// branch_resolve.v - 分支比较与控制流结算单元接口骨架（Interface v2.3，负责人：B）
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

    // TODO: 实现 6 种条件分支比较、目标地址计算、对齐检查与重定向生成

endmodule

`default_nettype wire
