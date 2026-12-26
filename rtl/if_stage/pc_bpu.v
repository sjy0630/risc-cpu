// pc_bpu.v - 同步取指控制与分支预测：维护当前 PC，并决定下一次取指地址。
// Source: docs/Interface.md (v2.3).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module pc_bpu #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer BPU_MODE = 0      // 0：始终预测不跳；1：1-bit BHT；2：2-bit BHT
) (
    input wire clk,                     // 全局时钟
    input wire rst_n,                   // 同步低有效复位；时钟上升沿将 pc 置为 RESET_PC
    input wire stall_if,                // 暂停常规取指；重定向和首拍填充可越过此暂停
    input wire stop_fetch,              // 停机标记已产生或已停机；禁止发出新取指请求
    input wire ex_redirect_en,          // EX 阶段确认需要控制流重定向（分支预测失败、jalr 预测失误、ecall、mret）
    input wire [31:0] ex_redirect_pc,   // 允许取指时，EX 重定向地址优先于首拍填充和预测地址
    input wire ex_bpu_update_en,        // EX 阶段有效分支/跳转指令结算完毕，使能更新 BTB 和 BHT
    input wire [31:0] ex_pc,            // EX 阶段分支指令自身的 PC（用于索引更新 BTB/BHT）
    input wire ex_actual_taken,         // EX 阶段分支指令的真实跳转方向
    input wire [31:0] ex_actual_target, // EX 阶段算出的真实跳转目标地址
    output wire [31:0] pc,              // 当前 IMEM 输出指令对应的 PC
    output wire [31:0] pc_plus4,        // 当前 PC + 4
    output wire [31:0] pc_next,         // 下一拍即将锁存的 PC（直接送入 IMEM 地址端）
    output wire imem_en,                // 本拍是否实际发出取指请求；包含首拍填充、重定向和停机优先级
    output wire if_valid,               // 当前 pc 与 imem_rdata 对应且有效；首拍请求后置 1
    output wire [31:0] if_pred_next_pc  // 预测的下一条指令地址（命中且预测跳时为 BTB_target，否则为 pc_plus4）
);

    reg [31:0] pc_reg;
    // 表示至少完成过一次同步读；暂停/停机时保留
    reg fetch_valid;

    assign pc = pc_reg;
    assign pc_plus4 = pc_reg + 32'd4;
    assign if_valid = fetch_valid;

    // 请求优先级：复位/停机禁止请求 > EX 重定向 > 首拍填充 > 常规取指
    // stall_if 只阻止常规取指；首拍尚无有效指令，需先读取 RESET_PC
    assign imem_en = rst_n && !stop_fetch &&
                     (ex_redirect_en || !fetch_valid || !stall_if);
    assign pc_next = !imem_en ? pc_reg :
                     ex_redirect_en ? ex_redirect_pc :
                     !fetch_valid ? pc_reg : if_pred_next_pc;

    // pc_next 同时送到 IMEM 地址端：同一上升沿，IMEM 读出该地址的指令
    // pc_reg 锁存该地址，使沿后的 pc 与 imem_rdata 对齐
    // 没有请求时，PC 和有效位保持；外部 IMEM 也应在 en=0 时保持输出
    always @(posedge clk) begin
        if (!rst_n) begin
            pc_reg <= RESET_PC;
            fetch_valid <= 1'b0;
        end else if (imem_en) begin
            pc_reg <= pc_next;
            fetch_valid <= 1'b1;
        end
    end

    // 综合时按参数选择预测器，静态模式不生成 BTB/BHT 存储
    generate
        if (BPU_MODE == 1 || BPU_MODE == 2) begin : gen_dynamic
            // PC[7:2] 选表项，PC[31:8] 为完整 tag
            // 低两位是字内偏移；此设计按 4 字节指令取指
            localparam integer INDEX_BITS = 6;
            localparam integer ENTRIES = 1 << INDEX_BITS;
            localparam integer TAG_BITS = 32 - INDEX_BITS - 2;

            // BTB 记录指令跳转位置，BHT 记录是否预测跳转
            reg [ENTRIES-1:0] btb_valid;
            reg [TAG_BITS-1:0] btb_tag [0:ENTRIES-1];
            reg [31:0] btb_target [0:ENTRIES-1];
            reg [1:0] bht [0:ENTRIES-1];
            // 查询使用 IF 当前 PC；训练使用 EX 已结算指令的 PC，两者可并行
            wire [INDEX_BITS-1:0] fetch_index = pc_reg[2 +: INDEX_BITS];
            wire [INDEX_BITS-1:0] update_index = ex_pc[2 +: INDEX_BITS];
            wire [TAG_BITS-1:0] fetch_tag = pc_reg[31:INDEX_BITS+2];
            wire [TAG_BITS-1:0] update_tag = ex_pc[31:INDEX_BITS+2];
            // 同一索引可能对应不同 PC，必须同时检查 valid 和 tag 才算命中
            wire hit = btb_valid[fetch_index] &&
                       btb_tag[fetch_index] == fetch_tag;
            // 1-bit 模式用最低位保存上一次方向；2-bit 模式用最高位作预测
            // 2-bit 状态：00 强不跳、01 弱不跳、10 弱跳、11 强跳
            wire predicted_taken = (BPU_MODE == 1) ?
                                   bht[fetch_index][0] : bht[fetch_index][1];
            integer i;

            // 只有 BTB 命中且 BHT 预测跳转时使用目标，否则顺序执行 PC+4
            assign if_pred_next_pc = (hit && predicted_taken) ?
                                     btb_target[fetch_index] : pc_plus4;

            always @(posedge clk) begin
                if (!rst_n) begin
                    // 清空 BTB；2-bit 计数器从弱不跳开始，1-bit 从不跳开始
                    btb_valid <= {ENTRIES{1'b0}};
                    for (i = 0; i < ENTRIES; i = i + 1) begin
                        btb_tag[i] <= {TAG_BITS{1'b0}};
                        btb_target[i] <= 32'b0;
                        bht[i] <= (BPU_MODE == 1) ? 2'b00 : 2'b01;
                    end
                end else if (ex_bpu_update_en) begin
                    // EX 给出真实方向和目标后训练；取指暂停/停机不屏蔽此更新
                    // 索引冲突时直接替换旧 tag 和目标；无条件跳转由 EX 按 taken=1 更新
                    btb_valid[update_index] <= 1'b1;
                    btb_tag[update_index] <= update_tag;
                    btb_target[update_index] <= ex_actual_target;
                    if (BPU_MODE == 1) begin
                        bht[update_index] <= {1'b0, ex_actual_taken};
                    end else if (!btb_valid[update_index] ||
                                 btb_tag[update_index] != update_tag) begin
                        // 新表项或 tag 冲突时，从 01 按本次结果训练，不继承旧指令历史
                        bht[update_index] <= ex_actual_taken ? 2'b10 : 2'b00;
                    end else if (ex_actual_taken) begin
                        // 实际跳转则加一，最大保持 11，避免计数器回绕
                        if (bht[update_index] != 2'b11)
                            bht[update_index] <= bht[update_index] + 2'b01;
                    end else begin
                        // 实际不跳则减一，最小保持 00
                        if (bht[update_index] != 2'b00)
                            bht[update_index] <= bht[update_index] - 2'b01;
                    end
                end
            end
        end else begin : gen_static
            // 默认 BPU_MODE=0，始终顺序取指；预测错误由 EX 重定向纠正
            assign if_pred_next_pc = pc_plus4;
        end
    endgenerate

endmodule

`default_nettype wire
