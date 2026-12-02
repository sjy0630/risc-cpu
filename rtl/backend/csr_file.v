// csr_file.v - 特权状态寄存器模块接口骨架（Interface v2.3，负责人：B）
`default_nettype none
`include "riscv_defines.vh"

module csr_file (
    input  wire        clk,            // 全局时钟
    input  wire        rst_n,          // 同步低有效复位
    input  wire        ex_valid,       // EX 阶段指令有效标志（用于纯组合 csr_access_err 判定）
    input  wire        ex_fire,        // 本拍有效 CSR/ecall/mret 被接受执行（门控所有状态写入）
    input  wire [11:0] csr_addr,       // CSR 访问地址
    input  wire [1:0]  csr_op,         // CSR 操作类型 (CSR_NOP / RW / RS / RC)
    input  wire        csr_re_mask,    // CSRRW(I) 且 rd=x0 时为 0；其余 CSR 指令为 1
    input  wire        csr_we_mask,    // 实际写使能（CSR_RW 为 1；CSR_RS/RC 仅当 rs1/uimm != 0 时为 1）
    input  wire [31:0] csr_wdata,      // CSR 写入操作数（rs1_fwd 或 5 位零扩展立即数）
    output wire [31:0] csr_rdata,      // 读出的 CSR 旧值（读掩码为 0 或非法地址返回 0）
    // 注意：csr_access_err 只能由 ex_valid 门控，严禁依赖 ex_fire，防止与 ex_stop 构成组合环
    output wire        csr_access_err, // 访问未实现 CSR 或写只读 CSR（纯组合判定）
    input  wire        is_ecall,       // EX 阶段触发 ecall
    input  wire        is_mret,        // EX 阶段执行 mret
    input  wire [31:0] ex_pc,          // 当前 ecall 指令的 PC
    input  wire        wb_inst_retire, // WB 阶段正常指令退休（驱动 minstret + 1）
    input  wire        halt,           // 已停机，冻结 mcycle 与 minstret
    output wire [31:0] mtvec_out,      // 直连 branch_resolve，供 ecall 跳转
    output wire [31:0] mepc_out        // 直连 branch_resolve，供 mret 返回
);

    // TODO: 实现最小机器模式 CSR 读写、异常状态更新及 mcycle/minstret 计数器

endmodule

`default_nettype wire
