// forwarding_unit.v - EX 操作数与 MEM 阶段 Store 写数据的前递控制。
// 接口依据：docs/Interface.md（v2.3）。
// 负责人：A。
// 纯组合逻辑，只输出数据选择信号；实际数据 MUX 和流水线停顿由其他模块处理。
`default_nettype none
`include "riscv_defines.vh"

module forwarding_unit #(
    parameter integer ENABLE_FORWARDING = 1     // 0：关闭全部前递；非 0：启用前递
) (
    input wire [4:0] ex_rs1,        // EX 阶段源寄存器 1
    input wire [4:0] ex_rs2,        // EX 阶段源寄存器 2
    input wire ex_valid,            // EX 指令有效
    input wire ex_uses_rs1,         // EX 真正读取 rs1
    input wire ex_uses_rs2,         // EX 真正读取 rs2
    input wire [4:0] mem_rs2,       // MEM 阶段源寄存器 2（用于 sw 写数据前递）
    input wire mem_mem_write,       // MEM 指令为 Store；门控 Store 数据前递
    input wire mem_valid,           // EX/MEM 阶段指令有效标志
    input wire mem_reg_write,       // EX/MEM 阶段指令是否写回寄存器
    input wire mem_forward_valid,   // MEM 阶段前递数据是否已就绪
    input wire [4:0] mem_rd,        // EX/MEM 阶段目标寄存器
    input wire wb_valid,            // MEM/WB 阶段指令有效标志
    input wire wb_reg_write,        // MEM/WB 阶段指令是否写回寄存器
    input wire [4:0] wb_rd,         // MEM/WB 阶段目标寄存器
    output wire [1:0] fwd_a_sel,    // EX 阶段操作数 A 前递选择 (FWD_NONE / EXMEM / MEMWB)
    output wire [1:0] fwd_b_sel,    // EX 阶段操作数 B 前递选择 (FWD_NONE / EXMEM / MEMWB)
    output wire fwd_mem_sel         // MEM 阶段 sw 写数据前递选择：0 = 原始 store_data，1 = wb_write_data
);

    wire mem_writer;
    wire wb_writer;
    wire mem_matches_rs1;
    wire mem_matches_rs2;

    // 只有有效、会写回且目标不是 x0 的指令，才可能提供前递数据。
    // 排除 rd == 0 后，读取 x0 也不会命中任何前递来源。
    assign mem_writer = mem_valid && mem_reg_write && (mem_rd != 5'd0);
    assign wb_writer = wb_valid && wb_reg_write && (wb_rd != 5'd0);

    // 先判断 MEM 是否写入当前源寄存器，不把数据就绪条件放进匹配条件。
    // MEM 指令比 WB 指令更新，即使 MEM 数据未就绪，也必须屏蔽旧的 WB 值。
    assign mem_matches_rs1 = mem_writer && (mem_rd == ex_rs1);
    assign mem_matches_rs2 = mem_writer && (mem_rd == ex_rs2);

    // rs1 前递：仅在启用前递、EX 指令有效且确实读取 rs1 时选择前递来源。
    // MEM 匹配：数据就绪选 EXMEM；未就绪（如 Load）选 NONE，不能回退到 WB。
    // MEM 不匹配：WB 匹配则选 MEMWB，否则选 NONE，使用原始操作数。
    // NONE 不代表数据一定可用；必要的 Load 相关停顿由冒险控制单元负责。
    assign fwd_a_sel = (ENABLE_FORWARDING != 0) && ex_valid && ex_uses_rs1
                     ? (mem_matches_rs1
                        ? (mem_forward_valid ? `FWD_EXMEM : `FWD_NONE)
                        : (wb_writer && (wb_rd == ex_rs1) ? `FWD_MEMWB : `FWD_NONE))
                     : `FWD_NONE;

    // rs2 与 rs1 独立判断，优先级相同；也用于 Store 写数据的 EX 阶段前递。
    assign fwd_b_sel = (ENABLE_FORWARDING != 0) && ex_valid && ex_uses_rs2
                     ? (mem_matches_rs2
                        ? (mem_forward_valid ? `FWD_EXMEM : `FWD_NONE)
                        : (wb_writer && (wb_rd == ex_rs2) ? `FWD_MEMWB : `FWD_NONE))
                     : `FWD_NONE;

    // WB -> MEM 的 Store 写数据前递：有效 Store 的 rs2 命中有效 WB 写者时，
    // 用 wb_write_data 替换已锁存的 store_data；其余情况保留原始 store_data。
    // 这条路径可在 Load 数据到达 WB 后，补齐相邻 Store 在 MEM 阶段要写的数据。
    // 它独立于 EX 阶段，不受 ex_valid / ex_uses_rs2 控制，也不负责 Store 地址。
    assign fwd_mem_sel = (ENABLE_FORWARDING != 0) && mem_valid && mem_mem_write
                       && wb_writer && (wb_rd == mem_rs2);

endmodule

`default_nettype wire
