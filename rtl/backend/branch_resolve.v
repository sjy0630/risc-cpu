// branch_resolve.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module branch_resolve (
    input wire ex_valid, // EX 阶段指令有效标志
    input wire ex_fire, // 本拍 EX 指令完成且允许结算；停机/故障指令不送普通分支结算
    input wire [31:0] ex_pc, // EX 阶段当前指令 PC
    input wire [31:0] ex_pc_plus4, // EX 阶段当前指令 PC + 4
    input wire [31:0] ex_imm, // 符号扩展后的立即数偏移量
    input wire [31:0] ex_rs1_fwd, // 经过前递后的 rs1 值（供 jalr 计算基址）
    input wire ex_is_branch, // 条件分支指令标志
    input wire ex_branch_cond_true, // ALU 输出的条件比较结果
    input wire ex_is_jal, // jal 指令标志
    input wire ex_is_jalr, // jalr 指令标志
    input wire ex_is_ecall, // ecall 指令标志
    input wire ex_is_mret, // mret 指令标志
    input wire [31:0] csr_mtvec, // 来自 CSR_File 的异常入口地址
    input wire [31:0] csr_mepc, // 来自 CSR_File 的异常返回地址
    input wire [31:0] ex_pred_next_pc, // IF 阶段做出的预测下一条指令地址
    output wire ex_actual_taken, // 分支/跳转指令实际是否发生跳转
    output wire [31:0] ex_actual_target, // 实际分支候选目标（条件分支即使未跳也输出 PC+imm；JALR 已清 bit 0）
    output wire ex_bpu_update_en, // ex_fire && ex_valid && (ex_is_branch || ex_is_jal || ex_is_jalr)
    output wire ex_redirect_en, // 有效结算时，预测下一 PC 与真实下一 PC 不匹配，或执行 ECALL/MRET
    output wire [31:0] ex_redirect_pc // 最终送往 PC MUX 的正确下一条指令地址
);

    // TODO: implement actual next-PC/target and prediction correction with fire gating.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
