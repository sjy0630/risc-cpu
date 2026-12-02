// pc_bpu.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module pc_bpu #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer BPU_MODE = 0
) (
    input wire clk, // 全局时钟
    input wire rst_n, // 全局复位（复位后 pc 初始化为 RESET_PC（默认 32'h0000_0000））
    input wire stall_if, // 冻结 PC 寄存器更新
    input wire stop_fetch, // 停机标记已产生或已停机；禁止发出新取指请求
    input wire ex_redirect_en, // EX 阶段确认需要控制流重定向（分支预测失败、jalr 预测失误、ecall、mret）
    input wire [31:0] ex_redirect_pc, // EX 阶段送回的正确重定向目标地址（优先级最高）
    input wire ex_bpu_update_en, // EX 阶段有效分支/跳转指令结算完毕，使能更新 BTB 和 BHT
    input wire [31:0] ex_pc, // EX 阶段分支指令自身的 PC（用于索引更新 BTB/BHT）
    input wire ex_actual_taken, // EX 阶段分支指令的真实跳转方向
    input wire [31:0] ex_actual_target, // EX 阶段算出的真实跳转目标地址
    output wire [31:0] pc, // 当前正在取指的 PC 值
    output wire [31:0] pc_plus4, // 当前 PC + 4
    output wire [31:0] pc_next, // 下一拍即将锁存的 PC（直接送入 IMEM 地址端）
    output wire imem_en, // 本拍是否实际发出取指请求；包含首拍填充、重定向和停机优先级
    output wire if_valid, // 当前 pc 与 imem_rdata 对应且有效；首拍请求后置 1
    output wire [31:0] if_pred_next_pc // 预测的下一条指令地址（命中且预测跳时为 BTB_target，否则为 pc_plus4）
);

    // TODO: implement synchronous fetch alignment, redirect/stall priorities, then BTB/BHT.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
