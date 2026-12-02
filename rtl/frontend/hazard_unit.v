// hazard_unit.v - 全局冒险检测与流水线控制单元接口骨架（Interface v2.3，负责人：A）
`default_nettype none
`include "riscv_defines.vh"

module hazard_unit #(
    parameter integer ENABLE_FORWARDING = 1
) (
    input  wire       id_valid,        // ID 阶段指令有效标志
    input  wire [4:0] id_rs1,          // ID 阶段源寄存器 1
    input  wire [4:0] id_rs2,          // ID 阶段源寄存器 2
    input  wire       id_uses_rs1,     // ID 是否真正读取 rs1
    input  wire       id_uses_rs2,     // ID 是否真正读取 rs2
    input  wire       id_mem_write,    // ID 是否为 Store（支持 Load->Store rs2 免停顿例外）
    input  wire       id_mem_read,     // ID 是否为 Load（单端口结构冒险）
    input  wire       id_is_sys_inst,  // ID 是否为系统指令（CSR / ecall / mret）
    input  wire       ex_valid,        // EX 阶段指令有效标志
    input  wire [4:0] ex_rd,           // EX 阶段目标寄存器
    input  wire       ex_reg_write,    // EX 是否写 GPR（无前递对照用）
    input  wire       ex_mem_write,    // EX 是否为 Store（单端口结构冒险）
    input  wire       ex_mem_read,     // EX 是否为 Load
    input  wire       ex_is_sys_inst,  // EX 是否为系统指令
    input  wire       ex_is_ecall,     // EX 是否为 ecall（触发 flush_mem，不锁存进 EX/MEM）
    input  wire       mem_valid,       // MEM 阶段指令有效标志
    input  wire       mem_reg_write,   // MEM 是否写 GPR（无前递对照用）
    input  wire [4:0] mem_rd,          // MEM 阶段目标寄存器
    input  wire       mem_is_sys_inst, // MEM 是否为系统指令
    input  wire       wb_valid,        // WB 阶段有效标志（系统指令排空用）
    input  wire       wb_is_sys_inst,  // WB 是否为系统指令
    input  wire       ex_md_wait,      // EX 乘除法等待（含启动当拍）
    input  wire       ex_redirect_en,  // EX 确认控制流重定向
    input  wire       ex_stop,         // EX 产生停机标记
    input  wire       stop_pending,    // 停机标记正在向 WB 传递或已停机
    output wire       stall_if,        // 冻结 PC 寄存器
    output wire       stall_id,        // 冻结 IF/ID 寄存器
    output wire       stall_ex,        // 冻结 ID/EX 寄存器
    output wire       flush_id,        // 清空 IF/ID 寄存器为气泡
    output wire       flush_ex,        // 清空 ID/EX 寄存器为气泡
    output wire       flush_mem        // 清空 EX/MEM 寄存器（覆盖 stop_pending、M 等待与 ecall）
);

    // TODO: 按 Interface.md 优先级表实现 stall / flush 逻辑

endmodule

`default_nettype wire
