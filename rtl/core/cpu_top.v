// cpu_top.v - 五级流水线。每级输出寄存器放在产生数据的一侧，IF/ID 在此显式连接。
// Source: docs/Interface.md (v2.3).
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
    input wire clk,                         // 系统主时钟
    input wire rst_n,                       // 系统同步复位
    output wire [31:0] imem_addr,           // 指令存储器读地址（直连 pc_next）
    output wire imem_en,                    // 来自 pc_bpu 的实际读请求使能
    input wire [31:0] imem_rdata,           // 从指令存储器读出的 32 位指令
    output wire [31:0] dmem_addr,           // Load 时为 EX 字节地址，Store 时为 MEM 字节地址；RAM 包装器自行转换为字索引
    output wire [31:0] dmem_st_addr,        // Store 字节地址（EX/MEM 寄存器输出，供 SoC 写译码，不参与 Load 路径）
    output wire dmem_en,                    // 数据存储器/MMIO 总片选使能
    output wire dmem_re,                    // 数据存储器/MMIO 显式读使能
    output wire [3:0] dmem_we,              // 4 位字节写掩码
    output wire [31:0] dmem_wdata,          // 写入数据存储器/MMIO 的 32 位对齐数据
    input wire [31:0] dmem_rdata,           // 从数据存储器/MMIO 读回的 32 位数据
    output wire halt,                       // 停止标记到达 WB 后置 1 并保持到复位；EBREAK 为正常测试结束，其余为故障
    output wire debug_wb_valid,             // 普通非异常指令退休事件；不包含 ECALL 与停机标记
    output wire [31:0] debug_wb_pc,         // 调试接口：WB 阶段退休指令的 PC
    output wire debug_wb_rf_we,             // 调试接口：WB 阶段通用寄存器实际写使能
    output wire [4:0] debug_wb_rf_wnum,     // 调试接口：WB 阶段写入的寄存器编号
    output wire [31:0] debug_wb_rf_wdata,   // 调试接口：WB 阶段写入的寄存器数据
    output wire [2:0] halt_reason,          // STOP_* 编码；halt 有效时可读
    output wire [31:0] halt_pc,             // 停机标记的指令 PC
    output wire debug_trap_valid,           // ECALL 的 EX 异常事件，非退休
    output wire [31:0] debug_trap_pc,       // 发生 ECALL 的 PC
    output wire [31:0] debug_trap_cause     // ECALL cause=11
);

    // 1. 数据通路。前缀表示信号当前所在的流水级。
    wire        if_valid;
    wire [31:0] if_pc, if_pc_plus4, if_pred_next_pc;
    wire        id_valid;
    wire [31:0] id_pc, id_pc_plus4, id_inst, id_pred_next_pc;
    wire [4:0]  id_rs1, id_rs2;
    wire        id_mem_read, id_mem_write, id_is_sys_inst, id_uses_rs1, id_uses_rs2;

    wire        ex_valid;
    wire [31:0] ex_pred_next_pc, ex_pc, ex_pc_plus4, ex_rdata1, ex_rdata2, ex_imm;
    wire [4:0]  ex_rs1, ex_rs2, ex_rd;
    wire        ex_mem_read, ex_mem_write;
    wire [2:0]  ex_mem_width;
    wire        ex_is_ecall, ex_is_sys_inst, ex_reg_write;
    wire [1:0]  ex_wb_sel;
    wire        ex_uses_rs1, ex_uses_rs2;
    wire [5:0]  ex_alu_ctrl, ex_branch_ctrl;
    wire [3:0]  ex_md_ctrl;
    wire [14:0] ex_csr_ctrl;
    wire [2:0]  ex_sys_ctrl;

    wire        mem_valid, mem_mul_valid;
    wire [31:0] mem_mul_result;
    wire [31:0] mem_pc, mem_alu_result, mem_store_data, mem_pc_plus4, mem_csr_rdata;
    wire [4:0]  mem_rs2, mem_rd;
    wire        mem_load, mem_store;
    wire [2:0]  mem_width;
    wire        mem_reg_write;
    wire [1:0]  mem_wb_sel;
    wire        mem_is_sys_inst;
    wire [2:0]  mem_stop_reason;

    wire        wb_valid;
    wire [31:0] wb_pc, wb_alu_result, wb_load_data, wb_pc_plus4, wb_csr_rdata;
    wire [4:0]  wb_rd;
    wire        wb_reg_write;
    wire [1:0]  wb_sel;
    wire        wb_is_sys_inst;
    wire [2:0]  wb_stop_reason;
    wire        wb_inst_retire, wb_we;
    wire [31:0] wb_data;

    // 2. 反向控制、前递与 EX 发出的访存请求。
    wire stall_if, stall_id, stall_ex, flush_id, flush_ex, flush_mem;
    wire ex_fire, ex_stop, ex_md_wait, ex_is_mul, stop_pending, stop_fetch;
    wire [2:0] ex_stop_reason;
    wire ex_redirect_en, ex_bpu_update_en, ex_actual_taken;
    wire [31:0] ex_redirect_pc, ex_actual_target;
    wire [1:0] fwd_a_sel, fwd_b_sel;
    wire fwd_mem_sel, mem_forward_valid, ex_load_en;
    wire [31:0] mem_forward_data, ex_load_addr;

    // IF：请求地址是 pc_next，返回指令与当前 if_pc 对齐。
    pc_bpu #(.RESET_PC(RESET_PC), .BPU_MODE(BPU_MODE)) u_if (
        .clk(clk), .rst_n(rst_n), .stall_if(stall_if), .stop_fetch(stop_fetch),
        .ex_redirect_en(ex_redirect_en), .ex_redirect_pc(ex_redirect_pc),
        .ex_bpu_update_en(ex_bpu_update_en), .ex_pc(ex_pc), .ex_actual_taken(ex_actual_taken),
        .ex_actual_target(ex_actual_target), .pc(if_pc), .pc_plus4(if_pc_plus4), .pc_next(imem_addr),
        .imem_en(imem_en), .if_valid(if_valid), .if_pred_next_pc(if_pred_next_pc)
    );

    if_id_reg u_if_id (
        .clk(clk), .rst_n(rst_n), .stall_id(stall_id), .flush_id(flush_id),
        .in_valid(if_valid), .in_pc(if_pc), .in_pc_plus4(if_pc_plus4), .in_inst(imem_rdata),
        .in_pred_next_pc(if_pred_next_pc),

        .if_id_valid(id_valid), .if_id_pc(id_pc), .if_id_pc_plus4(id_pc_plus4), .if_id_inst(id_inst),
        .if_id_pred_next_pc(id_pred_next_pc)
    );

    // ID → EX：寄存器堆、译码与立即数。
    id_stage #(.ENABLE_M(ENABLE_M), .ENABLE_CSR(ENABLE_CSR)) u_id (
        .clk(clk), .rst_n(rst_n), .stall_ex(stall_ex), .flush_ex(flush_ex),
        // 本拍 IF/ID
        .id_valid(id_valid), .id_pc(id_pc), .id_pc_plus4(id_pc_plus4), .id_inst(id_inst),
        .id_pred_next_pc(id_pred_next_pc),
        // 写回旁路
        .wb_we(wb_we), .wb_rd(wb_rd), .wb_data(wb_data),
        // 送到冒险检测的 ID 源信息
        .id_rs1(id_rs1), .id_rs2(id_rs2), .id_mem_read(id_mem_read), .id_mem_write(id_mem_write),
        .id_is_sys_inst(id_is_sys_inst), .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        // 下一拍 EX 的操作数与控制
        .ex_valid(ex_valid), .ex_pred_next_pc(ex_pred_next_pc), .ex_pc(ex_pc),
        .ex_pc_plus4(ex_pc_plus4), .ex_rdata1(ex_rdata1), .ex_rdata2(ex_rdata2), .ex_imm(ex_imm),
        .ex_rs1(ex_rs1), .ex_rs2(ex_rs2), .ex_rd(ex_rd), .ex_mem_read(ex_mem_read),
        .ex_mem_write(ex_mem_write), .ex_mem_width(ex_mem_width), .ex_is_ecall(ex_is_ecall),
        .ex_is_sys_inst(ex_is_sys_inst), .ex_reg_write(ex_reg_write), .ex_wb_sel(ex_wb_sel),
        .ex_uses_rs1(ex_uses_rs1), .ex_uses_rs2(ex_uses_rs2), .ex_alu_ctrl(ex_alu_ctrl),
        .ex_branch_ctrl(ex_branch_ctrl), .ex_md_ctrl(ex_md_ctrl), .ex_csr_ctrl(ex_csr_ctrl),
        .ex_sys_ctrl(ex_sys_ctrl)
    );

    // EX → MEM：前递选择、执行、分支与系统状态。
    ex_stage #(.ENABLE_M(ENABLE_M), .ENABLE_CSR(ENABLE_CSR)) u_ex (
        .clk(clk), .rst_n(rst_n), .flush_mem(flush_mem),
        // ID/EX 输出
        .ex_valid(ex_valid), .ex_pred_next_pc(ex_pred_next_pc), .ex_pc(ex_pc),
        .ex_pc_plus4(ex_pc_plus4), .ex_rdata1(ex_rdata1), .ex_rdata2(ex_rdata2), .ex_imm(ex_imm),
        .ex_rs1(ex_rs1), .ex_rs2(ex_rs2), .ex_rd(ex_rd), .ex_mem_read(ex_mem_read),
        .ex_mem_write(ex_mem_write), .ex_mem_width(ex_mem_width), .ex_is_ecall(ex_is_ecall),
        .ex_is_sys_inst(ex_is_sys_inst), .ex_reg_write(ex_reg_write), .ex_wb_sel(ex_wb_sel),
        .ex_uses_rs1(ex_uses_rs1), .ex_uses_rs2(ex_uses_rs2), .ex_alu_ctrl(ex_alu_ctrl),
        .ex_branch_ctrl(ex_branch_ctrl), .ex_md_ctrl(ex_md_ctrl), .ex_csr_ctrl(ex_csr_ctrl),
        .ex_sys_ctrl(ex_sys_ctrl),
        // 前递与执行许可
        .fwd_a_sel(fwd_a_sel), .fwd_b_sel(fwd_b_sel), .mem_forward_data(mem_forward_data),
        .wb_data(wb_data), .wb_inst_retire(wb_inst_retire), .halt(halt), .stop_pending(stop_pending),
        .ex_fire(ex_fire), .ex_stop(ex_stop), .ex_md_wait(ex_md_wait),
        .ex_stop_reason(ex_stop_reason), .ex_is_mul(ex_is_mul),
        // 返回 IF 的结算结果
        .ex_redirect_en(ex_redirect_en), .ex_bpu_update_en(ex_bpu_update_en),
        .ex_actual_taken(ex_actual_taken), .ex_redirect_pc(ex_redirect_pc),
        .ex_actual_target(ex_actual_target),
        // 同步读请求
        .ex_load_en(ex_load_en), .ex_load_addr(ex_load_addr),
        // 下一拍 MEM 的数据与控制
        .mem_valid(mem_valid), .mem_pc(mem_pc), .mem_alu_result(mem_alu_result),
        .mem_mul_valid(mem_mul_valid), .mem_mul_result(mem_mul_result),
        .mem_store_data(mem_store_data), .mem_pc_plus4(mem_pc_plus4), .mem_csr_rdata(mem_csr_rdata),
        .mem_rs2(mem_rs2), .mem_rd(mem_rd), .mem_load(mem_load), .mem_store(mem_store),
        .mem_width(mem_width), .mem_reg_write(mem_reg_write), .mem_wb_sel(mem_wb_sel),
        .mem_is_sys_inst(mem_is_sys_inst), .mem_stop_reason(mem_stop_reason)
    );

    // MEM → WB：共享 DMEM 端口、对齐与 Store 前递。
    mem_stage u_mem (
        .clk(clk), .rst_n(rst_n),
        // 停机后不再向 MEM/WB 送入有效指令
        .mem_valid(mem_valid && !halt), .mem_pc(mem_pc), .mem_alu_result(mem_alu_result),
        .mem_mul_valid(mem_mul_valid), .mem_mul_result(mem_mul_result),
        .mem_store_data(mem_store_data), .mem_pc_plus4(mem_pc_plus4), .mem_csr_rdata(mem_csr_rdata),
        .mem_rd(mem_rd), .mem_load(mem_load), .mem_store(mem_store), .mem_width(mem_width),
        .mem_reg_write(mem_reg_write), .mem_wb_sel(mem_wb_sel), .mem_is_sys_inst(mem_is_sys_inst),
        .mem_stop_reason(mem_stop_reason),
        // 读请求与前递
        .ex_load_en(ex_load_en), .fwd_mem_sel(fwd_mem_sel), .ex_load_addr(ex_load_addr),
        .wb_data(wb_data), .mem_forward_valid(mem_forward_valid), .mem_forward_data(mem_forward_data),
        // 单端口数据总线
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_en(dmem_en), .dmem_re(dmem_re),
        .dmem_we(dmem_we), .dmem_rdata(dmem_rdata),
        // 下一拍 WB 的数据与控制
        .wb_valid(wb_valid), .wb_pc(wb_pc), .wb_alu_result(wb_alu_result),
        .wb_load_data(wb_load_data), .wb_pc_plus4(wb_pc_plus4), .wb_csr_rdata(wb_csr_rdata),
        .wb_rd(wb_rd), .wb_reg_write(wb_reg_write), .wb_sel(wb_sel), .wb_is_sys_inst(wb_is_sys_inst),
        .wb_stop_reason(wb_stop_reason)
    );

    // WB：退休事件也供 CSR 的 minstret 使用。
    wb_stage u_wb (
        .rst_n(rst_n), .halt(halt), .wb_valid(wb_valid), .wb_alu_result(wb_alu_result),
        .wb_load_data(wb_load_data), .wb_pc_plus4(wb_pc_plus4), .wb_csr_rdata(wb_csr_rdata),
        .wb_rd(wb_rd), .wb_reg_write(wb_reg_write), .wb_sel(wb_sel),
        .wb_stop_reason(wb_stop_reason), .wb_inst_retire(wb_inst_retire), .wb_we(wb_we),
        .wb_data(wb_data)
    );

    // 3. 全局控制。前递只给出选择信号，数据 MUX 放在使用处。
    forwarding_unit #(.ENABLE_FORWARDING(ENABLE_FORWARDING)) u_forward (
        .ex_rs1(ex_rs1), .ex_rs2(ex_rs2), .ex_valid(ex_valid), .ex_uses_rs1(ex_uses_rs1),
        .ex_uses_rs2(ex_uses_rs2),
        .mem_rs2(mem_rs2), .mem_mem_write(mem_store), .mem_valid(mem_valid),
        .mem_reg_write(mem_reg_write), .mem_forward_valid(mem_forward_valid), .mem_rd(mem_rd),
        .wb_valid(wb_valid), .wb_reg_write(wb_reg_write), .wb_rd(wb_rd),
        .fwd_a_sel(fwd_a_sel), .fwd_b_sel(fwd_b_sel), .fwd_mem_sel(fwd_mem_sel)
    );

    hazard_unit #(.ENABLE_FORWARDING(ENABLE_FORWARDING)) u_hazard (
        .id_valid(id_valid), .id_rs1(id_rs1), .id_rs2(id_rs2), .id_uses_rs1(id_uses_rs1),
        .id_uses_rs2(id_uses_rs2), .id_mem_write(id_mem_write), .id_mem_read(id_mem_read),
        .id_is_sys_inst(id_is_sys_inst),
        .ex_valid(ex_valid), .ex_rd(ex_rd), .ex_reg_write(ex_reg_write), .ex_mem_write(ex_mem_write),
        .ex_mem_read(ex_mem_read), .ex_is_mul(ex_is_mul),
        .ex_is_sys_inst(ex_is_sys_inst), .ex_is_ecall(ex_is_ecall),
        .mem_valid(mem_valid), .mem_reg_write(mem_reg_write), .mem_rd(mem_rd),
        .mem_is_sys_inst(mem_is_sys_inst),
        .wb_valid(wb_valid), .wb_is_sys_inst(wb_is_sys_inst),
        .ex_md_wait(ex_md_wait), .ex_redirect_en(ex_redirect_en), .ex_stop(ex_stop),
        .stop_pending(stop_pending),
        .stall_if(stall_if), .stall_id(stall_id), .stall_ex(stall_ex), .flush_id(flush_id),
        .flush_ex(flush_ex), .flush_mem(flush_mem)
    );

    stop_control u_stop (
        .clk(clk), .rst_n(rst_n), .ex_valid(ex_valid), .ex_md_wait(ex_md_wait),
        .ex_stop_reason(ex_stop_reason), .wb_valid(wb_valid), .wb_stop_reason(wb_stop_reason),
        .wb_pc(wb_pc), .ex_fire(ex_fire), .ex_stop(ex_stop), .stop_fetch(stop_fetch),
        .stop_pending(stop_pending), .halt(halt), .halt_reason(halt_reason), .halt_pc(halt_pc)
    );

    // 4. 调试接口。ECALL 在 EX 报告，普通指令在 WB 报告。
    // Store 地址直接取自 EX/MEM 寄存器输出，SoC 的写译码与 EX 级地址加法器解耦。
    assign dmem_st_addr = mem_alu_result;

    assign debug_wb_valid = wb_inst_retire;
    assign debug_wb_pc = wb_pc;
    assign debug_wb_rf_we = wb_we;
    assign debug_wb_rf_wnum = wb_rd;
    assign debug_wb_rf_wdata = wb_data;
    assign debug_trap_valid = ex_fire && ex_is_ecall;
    assign debug_trap_pc = ex_pc;
    assign debug_trap_cause = 32'd11;
endmodule

`default_nettype wire
