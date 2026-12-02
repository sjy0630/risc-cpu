// hazard_unit.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module hazard_unit #(
    parameter integer ENABLE_FORWARDING = 1
) (
    input wire id_valid, // ID 阶段指令有效标志
    input wire [4:0] id_rs1, // ID 阶段源寄存器 1
    input wire [4:0] id_rs2, // ID 阶段源寄存器 2
    input wire id_uses_rs1, // ID 阶段指令是否真正读取 rs1
    input wire id_uses_rs2, // ID 阶段指令是否真正读取 rs2
    input wire id_mem_write, // ID 阶段是否为 Store 指令（前递启用且仅 rs2 依赖前一条 Load 时，可通过 MEM/WB -> MEM 前递免除停顿）
    input wire id_mem_read, // ID 是否为 Load（用于单端口结构冒险）
    input wire id_is_sys_inst, // ID 阶段检测到系统指令（CSR / ecall / mret）
    input wire ex_valid, // EX 阶段指令有效标志
    input wire [4:0] ex_rd, // EX 阶段目标寄存器
    input wire ex_reg_write, // EX 是否写 GPR（无前递模式 RAW 检测）
    input wire ex_mem_write, // EX 是否为 Store（结构冒险）
    input wire ex_mem_read, // EX 阶段是否为 Load 指令
    input wire ex_is_sys_inst, // EX 阶段正在执行系统指令
    input wire mem_valid, // MEM 阶段指令有效标志
    input wire mem_reg_write, // MEM 是否写 GPR（无前递模式 RAW 检测）
    input wire [4:0] mem_rd, // MEM 目的寄存器编号
    input wire mem_is_sys_inst, // MEM 阶段正在传递系统指令
    input wire wb_valid, // WB 有效位（系统指令进入前排空）
    input wire wb_is_sys_inst, // WB 是否为系统指令
    input wire ex_md_wait, // EX 为 M 指令且结果尚未完成；含启动当拍
    input wire ex_redirect_en, // EX 阶段确认需要控制流重定向
    input wire ex_stop, // EX 产生停机标记
    input wire stop_pending, // 停机标记正在向 WB 传递或已停机
    output wire stall_if, // 冻结 PC 寄存器
    output wire stall_id, // 冻结 IF/ID 寄存器
    output wire stall_ex, // 冻结 ID/EX 寄存器
    output wire flush_id, // 清空 IF/ID 寄存器为气泡
    output wire flush_ex, // 清空 ID/EX 寄存器为气泡
    output wire flush_mem // 清空 EX/MEM；M 等待或 ECALL 另由顶层取消普通指令传递
);

    // TODO: implement the priority table, Load-Use, single-port conflict, M wait and serialization.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
