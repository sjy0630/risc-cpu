// hazard_unit.v - 全局冒险检测与流水线控制单元（Interface v2.3，负责人：A）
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
    input  wire       id_mem_write,    // ID 是否为 Store（支持 Load/MUL 到 Store 的 rs2 前递）
    input  wire       id_mem_read,     // ID 是否为 Load（单端口结构冒险）
    input  wire       id_is_sys_inst,  // ID 是否为系统指令（CSR / ecall / mret）
    input  wire       ex_valid,        // EX 阶段指令有效标志
    input  wire [4:0] ex_rd,           // EX 阶段目标寄存器
    input  wire       ex_reg_write,    // EX 是否写 GPR（无前递对照用）
    input  wire       ex_mem_write,    // EX 是否为 Store（单端口结构冒险）
    input  wire       ex_mem_read,     // EX 是否为 Load
    input  wire       ex_is_mul,       // EX 为流水乘法，结果在 WB 可前递
    input  wire       ex_is_sys_inst,  // EX 是否为系统指令
    input  wire       ex_is_ecall,     // EX 是否为 ecall（触发 flush_mem，不锁存进 EX/MEM）
    input  wire       mem_valid,       // MEM 阶段指令有效标志
    input  wire       mem_reg_write,   // MEM 是否写 GPR（无前递对照用）
    input  wire [4:0] mem_rd,          // MEM 阶段目标寄存器
    input  wire       mem_is_sys_inst, // MEM 是否为系统指令
    input  wire       wb_valid,        // WB 阶段有效标志（系统指令排空用）
    input  wire       wb_is_sys_inst,  // WB 是否为系统指令
    input  wire       ex_md_wait,      // EX 除法/取余等待（含启动当拍）
    input  wire       ex_redirect_en,  // EX 确认控制流重定向
    input  wire       ex_stop,         // EX 产生停机标记
    input  wire       stop_pending,    // 停机标记正在向 WB 传递或已停机
    output wire       stall_if,        // 冻结 PC 寄存器
    output wire       stall_id,        // 冻结 IF/ID 寄存器
    output wire       stall_ex,        // 冻结 ID/EX 寄存器
    output wire       flush_id,        // 清空 IF/ID 寄存器为气泡
    output wire       flush_ex,        // 清空 ID/EX 寄存器为气泡
    output wire       flush_mem        // 清空 EX/MEM 寄存器（覆盖 stop_pending、除法等待与 ecall）
);

    // 本模块为纯组合逻辑：检测当前各级的依赖关系，决定下个时钟沿保持或清空哪些寄存器。
    // 只比较 ID 真正读取的源寄存器，避免把立即数字段误判为依赖。
    // 指令有效性、写回使能及 rd != x0 的条件在下面的冒险判断中补齐。
    wire ex_rs1_match = id_uses_rs1 && (id_rs1 == ex_rd);
    wire ex_rs2_match = id_uses_rs2 && (id_rs2 == ex_rd);
    wire mem_rs1_match = id_uses_rs1 && (id_rs1 == mem_rd);
    wire mem_rs2_match = id_uses_rs2 && (id_rs2 == mem_rd);

    // Load 和乘法都在 MEM 产生结果，紧随其后的 EX 消费者需等 1 拍。
    // Store 的 rs1 是地址基址，依赖时必须等；rs2 是写入数据，
    // 若只有 rs2 依赖，可在 Store 到达 MEM 时由 MEM/WB 前递，因此不必停顿。
    wire late_use_hazard = id_valid && ex_valid && (ex_mem_read || ex_is_mul) &&
                           (ex_rd != 5'd0) &&
                           (ex_rs1_match || (ex_rs2_match && !id_mem_write));
    // 无前递时，ID 必须等待 EX/MEM 中所有匹配的 GPR 写者，包括 Store 的 rs2 依赖。
    // x0 恒为零，不构成依赖；WB 由寄存器堆同拍旁路提供数据，无需在此等待。
    wire raw_hazard = id_valid &&
                      ((ex_valid && ex_reg_write && (ex_rd != 5'd0) &&
                        (ex_rs1_match || ex_rs2_match)) ||
                       (mem_valid && mem_reg_write && (mem_rd != 5'd0) &&
                        (mem_rs1_match || mem_rs2_match)));
    wire data_hazard = (ENABLE_FORWARDING != 0) ? late_use_hazard : raw_hazard;
    // 单端口 DMEM：Store 在 MEM 写，Load 在 EX 发读请求。
    // 若相邻 Store/Load 同时推进，下拍会争用端口，因此提前让 ID 中的 Load 等 1 拍。
    wire structural_hazard = id_valid && id_mem_read && ex_valid && ex_mem_write;
    // 系统指令串行执行：进入 EX 前等较老指令全部排空；
    // 自身处于 EX/MEM/WB 时，阻止年轻指令进入 EX。气泡中的标志不参与判断。
    wire system_hazard =
        (id_valid && id_is_sys_inst && (ex_valid || mem_valid || wb_valid)) ||
        (ex_valid && ex_is_sys_inst) ||
        (mem_valid && mem_is_sys_inst) ||
        (wb_valid && wb_is_sys_inst);

    // stall 保持原指令，flush 清空为无效气泡；流水寄存器内部应让 flush 优先于 stall。
    // 以下按 Interface.md 从高到低匹配，6 位依次为：
    // {冻结 PC, 冻结 IF/ID, 冻结 ID/EX, 清空 IF/ID, 清空 ID/EX, 清空 EX/MEM}。
    // stop_pending：停止取指并清空前三级，较老 MEM 指令仍可流向 WB。
    // ex_stop：冲刷年轻指令，但保留 EX->MEM 通路，让本条停机标记继续传递。
    // 重定向：清除错误路径并允许 PC 跳转；ECALL 额外清空 EX/MEM，不作为普通指令退休。
    // 除法等待：保持前端与当前 EX 指令，向 MEM 插入气泡，避免未完成指令重复流入。
    // 其他冒险：保持 PC、IF/ID，向 EX 插入气泡，让较老指令继续执行并解除依赖。
    // 复位由流水寄存器自行处理；ex_stop、ex_redirect_en、ex_md_wait 由上游有效事件门控。
    assign {stall_if, stall_id, stall_ex, flush_id, flush_ex, flush_mem} =
        stop_pending   ? 6'b100111 :
        ex_stop        ? 6'b100110 :
        ex_redirect_en ? {5'b00011, (ex_valid && ex_is_ecall)} :
        ex_md_wait     ? 6'b111001 :
        (system_hazard || structural_hazard || data_hazard) ? 6'b110010 :
                         6'b000000;

endmodule

`default_nettype wire
