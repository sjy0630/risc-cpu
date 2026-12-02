// csr_file.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module csr_file (
    input wire clk, // 全局时钟
    input wire rst_n, // 全局复位
    input wire ex_valid, // EX 阶段指令有效标志（门控所有 CSR 状态修改）
    input wire ex_fire, // 本拍有效 CSR/ECALL/MRET 被接受执行；状态只更新一次
    input wire [11:0] csr_addr, // CSR 访问地址
    input wire [1:0] csr_op, // CSR 操作类型 (CSR_NOP / RW / RS / RC)
    input wire csr_re_mask, // CSRRW/CSRRWI 且 rd=x0 时为 0；其余 CSR 指令为 1
    input wire csr_we_mask, // 实际写使能（CSR_RW 为 1；CSR_RS/RC 仅当 rs1_or_uimm != 5'd0 时为 1）
    input wire [31:0] csr_wdata, // CSR 写入操作数（rs1_data 或 5 位立即数零扩展值）
    output wire [31:0] csr_rdata, // 读出的 CSR 旧值；读掩码为 0 时可返回 0，非法地址返回 0 但必须报告访问错误
    output wire csr_access_err, // 访问不支持的 CSR 或请求写只读 CSR；纯组合判定，不修改状态
    input wire is_ecall, // EX 阶段触发 ecall（写入 mepc <= ex_pc、mcause <= 11，更新 mstatus）
    input wire is_mret, // EX 阶段执行 mret（恢复 mstatus 状态）
    input wire [31:0] ex_pc, // 当前 ecall 指令的 PC
    input wire wb_inst_retire, // WB 阶段有效非异常指令退休（驱动 minstret 计数器 +1）
    input wire halt, // 已停机；冻结周期与退休计数
    output wire [31:0] mtvec_out, // 直连 branch_resolve，供 ecall 跳转使用
    output wire [31:0] mepc_out // 直连 branch_resolve，供 mret 返回使用
);

    // TODO: implement optional minimal M-mode CSR access, trap state and counters.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
