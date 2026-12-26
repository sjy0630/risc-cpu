// ex_stage.v - EX 操作数选择、执行与 EX/MEM 寄存器。
// Source: docs/Interface.md (v2.3).
`default_nettype none
`include "riscv_defines.vh"

module ex_stage #(
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0
) (
    input wire clk, rst_n, flush_mem,
    input  wire        ex_valid,
    input  wire [31:0] ex_pred_next_pc, ex_pc, ex_pc_plus4, ex_rdata1, ex_rdata2, ex_imm,
    input  wire [4:0]  ex_rs1, ex_rs2, ex_rd,
    input  wire        ex_mem_read, ex_mem_write,
    input  wire [2:0]  ex_mem_width,
    input  wire        ex_is_ecall, ex_is_sys_inst, ex_reg_write,
    input  wire [1:0]  ex_wb_sel,
    input  wire        ex_uses_rs1, ex_uses_rs2,
    input  wire [5:0]  ex_alu_ctrl, ex_branch_ctrl,
    input  wire [3:0]  ex_md_ctrl,
    input  wire [14:0] ex_csr_ctrl,
    input  wire [2:0]  ex_sys_ctrl,

    input wire [1:0]  fwd_a_sel, fwd_b_sel,
    input wire [31:0] mem_forward_data, wb_data,
    input wire        wb_inst_retire, halt, stop_pending, ex_fire, ex_stop,
    output wire       ex_md_wait, ex_is_mul,
    output wire [2:0] ex_stop_reason,

    // 给 IF 的重定向与训练，以及发往单端口 DMEM 的同步读请求。
    output wire        ex_redirect_en, ex_bpu_update_en, ex_actual_taken,
    output wire [31:0] ex_redirect_pc, ex_actual_target,
    output wire        ex_load_en,
    output wire [31:0] ex_load_addr,

    output wire        mem_valid, mem_mul_valid,
    output wire [31:0] mem_mul_result,
    output wire [31:0] mem_pc, mem_alu_result, mem_store_data, mem_pc_plus4,
    output wire [31:0] mem_csr_rdata,
    output wire [4:0]  mem_rs2, mem_rd,
    output wire        mem_load, mem_store,
    output wire [2:0]  mem_width,
    output wire        mem_reg_write,
    output wire [1:0]  mem_wb_sel,
    output wire        mem_is_sys_inst,
    output wire [2:0]  mem_stop_reason
);

    // 与 id_stage 末尾的字段顺序一致。下文全部使用独立的信号名。
    wire [3:0]  ex_alu_op;
    wire        ex_alu_src_a, ex_alu_src_b, ex_is_branch;
    wire [2:0]  ex_branch_op;
    wire        ex_is_jal, ex_is_jalr, ex_is_md;
    wire [2:0]  ex_md_op;
    wire [11:0] ex_csr_addr;
    wire [1:0]  ex_csr_op;
    wire        ex_csr_imm_en, ex_is_ebreak, ex_is_mret, ex_illegal_inst;
    assign {ex_alu_op, ex_alu_src_a, ex_alu_src_b} = ex_alu_ctrl;
    assign {ex_is_branch, ex_branch_op, ex_is_jal, ex_is_jalr} = ex_branch_ctrl;
    assign {ex_is_md, ex_md_op} = ex_md_ctrl;
    assign {ex_csr_addr, ex_csr_op, ex_csr_imm_en} = ex_csr_ctrl;
    assign {ex_is_ebreak, ex_is_mret, ex_illegal_inst} = ex_sys_ctrl;

    // 先前递寄存器值，再选 PC 和立即数。分支比较、Store 和 M 单元共用前递结果。
    wire [31:0] rs1_fwd = (fwd_a_sel == `FWD_EXMEM) ? mem_forward_data :
                          (fwd_a_sel == `FWD_MEMWB) ? wb_data : ex_rdata1;
    wire [31:0] rs2_fwd = (fwd_b_sel == `FWD_EXMEM) ? mem_forward_data :
                          (fwd_b_sel == `FWD_MEMWB) ? wb_data : ex_rdata2;

    wire [31:0] alu_result;
    alu u_alu (
        .src_a(ex_alu_src_a ? ex_pc : rs1_fwd),
        .src_b(ex_alu_src_b ? ex_imm : rs2_fwd),
        .alu_op(ex_alu_op), .alu_result(alu_result)
    );

    // Load/Store 地址专用加法器 rs1_fwd + imm，与通用 ALU 并行。
    // 地址不再经过 ALU 的源选择与操作码选择逻辑，缩短 EX -> DMEM/MMIO 的组合路径。
    wire [31:0] lsu_addr_sum = rs1_fwd + ex_imm;

    // 乘法和普通 ALU 指令一样发射，只有除法/取余会保持 ID/EX。
    assign ex_is_mul = ex_is_md && !ex_md_op[2];
    wire ex_is_div = ex_is_md && ex_md_op[2];
    wire [31:0] div_result;
    wire div_busy, div_done;
    wire mul_issue = ex_fire && ex_is_mul && !flush_mem;
    wire div_start = rst_n && ex_valid && ex_is_div && !stop_pending && !div_busy && !div_done;
    assign ex_md_wait = ex_valid && ex_is_div && !div_done;

    generate
        if (ENABLE_M != 0) begin : gen_m
            mul_div u_mul_div (
                .clk(clk), .rst_n(rst_n), .start(mul_issue || div_start), .md_op(ex_md_op),
                .src_a(rs1_fwd), .src_b(rs2_fwd),
                .mul_valid(mem_mul_valid), .mul_result(mem_mul_result),
                .div_busy(div_busy), .div_done(div_done), .div_result(div_result)
            );
        end else begin : gen_no_m
            assign mem_mul_valid = 1'b0;
            assign mem_mul_result = 32'd0;
            assign div_busy = 1'b0;
            assign div_done = 1'b0;
            assign div_result = 32'd0;
        end
    endgenerate

    // CSRRS/RC 判断的是源寄存器编号或 zimm 是否为零，不能判断寄存器内容。
    wire [31:0] mtvec, mepc, csr_rdata;
    wire csr_err;
    generate
        if (ENABLE_CSR != 0) begin : gen_csr
            csr_file u_csr (
                .clk(clk), .rst_n(rst_n), .ex_valid(ex_valid), .ex_fire(ex_fire),
                .csr_addr(ex_csr_addr), .csr_op(ex_csr_op),
                .csr_re_mask((ex_csr_op != `CSR_RW) || (ex_rd != 5'd0)),
                .csr_we_mask((ex_csr_op == `CSR_RW) || (ex_rs1 != 5'd0)),
                .csr_wdata(ex_csr_imm_en ? ex_imm : rs1_fwd),
                .csr_rdata(csr_rdata), .csr_access_err(csr_err),
                .is_ecall(ex_is_ecall), .is_mret(ex_is_mret), .ex_pc(ex_pc),
                .wb_inst_retire(wb_inst_retire), .halt(halt),
                .mtvec_out(mtvec), .mepc_out(mepc)
            );
        end else begin : gen_no_csr
            assign mtvec = 32'd0;
            assign mepc = 32'd0;
            assign csr_rdata = 32'd0;
            assign csr_err = 1'b0;
        end
    endgenerate

    wire target_err, addr_err;
    branch_resolve u_branch (
        .ex_valid(ex_valid), .ex_fire(ex_fire), .ex_pc(ex_pc), .ex_pc_plus4(ex_pc_plus4),
        .ex_imm(ex_imm), .ex_rs1_fwd(rs1_fwd), .ex_rs2_fwd(rs2_fwd),
        .ex_is_branch(ex_is_branch), .ex_branch_op(ex_branch_op),
        .ex_is_jal(ex_is_jal), .ex_is_jalr(ex_is_jalr),
        .ex_is_ecall(ex_is_ecall), .ex_is_mret(ex_is_mret),
        .csr_mtvec(mtvec), .csr_mepc(mepc), .ex_pred_next_pc(ex_pred_next_pc),
        .ex_actual_taken(ex_actual_taken), .ex_actual_target(ex_actual_target),
        .ex_target_misaligned(target_err), .ex_bpu_update_en(ex_bpu_update_en),
        .ex_redirect_en(ex_redirect_en), .ex_redirect_pc(ex_redirect_pc)
    );

    lsu_addr_check u_addr_check (
        .addr_low2(lsu_addr_sum[1:0]), .mem_read(ex_mem_read), .mem_write(ex_mem_write),
        .mem_width(ex_mem_width), .misaligned_err(addr_err)
    );

    // 故障判断必须独立于 ex_fire，避免和 stop_control 构成组合环。
    assign ex_stop_reason = ex_illegal_inst ? `STOP_ILLEGAL :
                            ex_is_ebreak    ? `STOP_EBREAK  :
                            target_err     ? `STOP_IALIGN  :
                            csr_err        ? `STOP_CSR     :
                            addr_err       ? (ex_mem_read ? `STOP_LALIGN : `STOP_SALIGN) :
                                             `STOP_NONE;
    assign ex_load_en = ex_fire && ex_mem_read;
    assign ex_load_addr = lsu_addr_sum;

    // 故障指令只传递停机标记和 PC。ECALL 经 flush_mem 插入气泡。
    wire [31:0] ex_result = ex_is_div ? div_result : alu_result;
    ex_mem_reg u_ex_mem (
        .clk(clk), .rst_n(rst_n), .flush_mem(flush_mem),
        .in_valid(ex_fire || ex_stop), .in_pc(ex_pc), .in_alu_result(ex_result),
        .in_store_data(rs2_fwd), .in_pc_plus4(ex_pc_plus4), .in_csr_rdata(csr_rdata), .in_rs2(ex_rs2),
        .in_rd(ex_rd), .in_mem_read(ex_load_en), .in_mem_write(ex_fire && ex_mem_write),
        .in_mem_width(ex_mem_width), .in_reg_write(ex_fire && ex_reg_write), .in_wb_sel(ex_wb_sel),
        .in_is_sys_inst(ex_is_sys_inst), .in_stop_reason(ex_stop_reason),

        .ex_mem_valid(mem_valid), .ex_mem_pc(mem_pc), .ex_mem_alu_result(mem_alu_result),
        .ex_mem_store_data(mem_store_data), .ex_mem_pc_plus4(mem_pc_plus4),
        .ex_mem_csr_rdata(mem_csr_rdata), .ex_mem_rs2(mem_rs2), .ex_mem_rd(mem_rd),
        .ex_mem_mem_read(mem_load), .ex_mem_mem_write(mem_store),
        .ex_mem_mem_width(mem_width), .ex_mem_reg_write(mem_reg_write),
        .ex_mem_wb_sel(mem_wb_sel), .ex_mem_is_sys_inst(mem_is_sys_inst),
        .ex_mem_stop_reason(mem_stop_reason)
    );
endmodule

`default_nettype wire
