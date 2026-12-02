// cpu_top.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: C.
`default_nettype none
`include "riscv_defines.vh"

module cpu_top #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer ENABLE_FORWARDING = 1,
    parameter integer BPU_MODE = 0,
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0
) (
    input wire clk, // 系统主时钟
    input wire rst_n, // 系统同步复位
    output wire [31:0] imem_addr, // 指令存储器读地址（直连 pc_next）
    output wire imem_en, // 来自 pc_bpu 的实际读请求使能，非简单 !stall_if
    input wire [31:0] imem_rdata, // 从指令存储器读出的 32 位指令
    output wire [31:0] dmem_addr, // Load 时为 EX 字节地址，Store 时为 MEM 字节地址；RAM 包装器自行转换为字索引
    output wire dmem_en, // 数据存储器/MMIO 总片选使能
    output wire dmem_re, // 数据存储器/MMIO 显式读使能
    output wire [3:0] dmem_we, // 4 位字节写掩码
    output wire [31:0] dmem_wdata, // 写入数据存储器/MMIO 的 32 位对齐数据
    input wire [31:0] dmem_rdata, // 从数据存储器/MMIO 读回的 32 位数据
    output wire halt, // 停止标记到达 WB 后置 1 并保持到复位；EBREAK 为正常测试结束，其余为故障
    output wire debug_wb_valid, // 普通非异常指令退休事件；不包含 ECALL 与停机标记
    output wire [31:0] debug_wb_pc, // 调试接口：WB 阶段退休指令的 PC
    output wire debug_wb_rf_we, // 调试接口：WB 阶段通用寄存器实际写使能
    output wire [4:0] debug_wb_rf_wnum, // 调试接口：WB 阶段写入的寄存器编号
    output wire [31:0] debug_wb_rf_wdata, // 调试接口：WB 阶段写入的寄存器数据
    output wire [2:0] halt_reason, // STOP_* 编码；halt 有效时可读
    output wire [31:0] halt_pc, // 停机标记的指令 PC
    output wire debug_trap_valid, // ECALL 的 EX 异常事件，非退休；P2
    output wire [31:0] debug_trap_pc, // 发生 ECALL 的 PC
    output wire [31:0] debug_trap_cause // ECALL cause=11
);

    // TODO: declare internal stage nets, instantiate all modules, wire forwarding/memory/stop/retire logic. No instances yet.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
