// decoder.v - combinational RV32I decoder with optional M and CSR support.
// Source: docs/Interface.md (v2.3).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module decoder #(
    parameter integer ENABLE_M = 0,     // 非零时支持全部 8 条 RV32M 乘除法指令
    parameter integer ENABLE_CSR = 0    // 控制 CSR、ECALL、MRET；EBREAK 始终支持
) (
    input wire [31:0] inst,             // 来自 IF/ID 寄存器的 32 位指令机器码
    output wire [4:0] rs1,              // 源寄存器 1 编号 (inst[19:15])
    output wire [4:0] rs2,              // 源寄存器 2 编号 (inst[24:20])
    output wire [4:0] rd,               // 目标寄存器编号 (inst[11:7])
    output reg uses_rs1,                // 1 = 当前指令真正读取 rs1（用于精确冒险检测与前递）
    output reg uses_rs2,                // 1 = 当前指令真正读取 rs2（I 型/Load/JALR/U/J 型为 0）
    output wire [11:0] csr_addr,        // CSR 寄存器地址 (inst[31:20])
    output reg [2:0] imm_type,          // 立即数类型编码 (IMM_I ~ IMM_Z)
    output reg [3:0] alu_op,            // ALU 运算操作码
    output reg alu_src_a,               // ALU 输入 A 选择：0 = rs1_data，1 = PC（用于 auipc）
    output reg alu_src_b,               // ALU 输入 B 选择：0 = rs2_data，1 = imm
    output reg is_md,                   // 当前为 M 扩展乘除法指令
    output wire [2:0] md_op,            // 乘除法具体操作编码
    output reg is_branch,               // 条件分支指令 (beq/bne/blt/bge/bltu/bgeu)
    output wire [2:0] branch_op,        // 分支比较类型 (funct3)
    output reg is_jal,                  // 无条件直接跳转 (jal)
    output reg is_jalr,                 // 无条件寄存器间接跳转 (jalr)
    output reg mem_read,                // 数据存储器读使能 (lb/lh/lw/lbu/lhu)
    output reg mem_write,               // 数据存储器写使能 (sb/sh/sw)
    output wire [2:0] mem_width,        // 访存宽度与符号扩展控制 (funct3)
    output reg reg_write,               // 通用寄存器堆写使能
    output reg [1:0] wb_sel,            // 写回数据源选择 (WB_ALU / WB_MEM / WB_PC4 / WB_CSR)
    output reg [1:0] csr_op,            // CSR 操作类型 (CSR_NOP / RW / RS / RC)
    output reg csr_imm_en,              // 1 = CSR 操作数来自 5 位零扩展立即数
    output reg is_ecall,                // 环境调用指令 (ecall)
    output reg is_ebreak,               // 断点指令 (ebreak)
    output reg is_mret,                 // 机器模式异常返回指令 (mret)
    output reg is_sys_inst,             // CSR / ECALL / MRET；按全流水线排空规则串行化
    output reg illegal_inst             // 非法/未实现编码；写使能清零，随后产生故障停机标记
);

    // opcode 确定指令类别，funct3/funct7 区分具体操作并检查保留编码。
    wire [6:0] opcode = inst[6:0];
    wire [2:0] funct3 = inst[14:12];
    wire [6:0] funct7 = inst[31:25];

    // 字段始终直接输出；是否读取寄存器由 uses_rs1/uses_rs2 决定，这样立即数占用 rs1/rs2 字段时，不会被误判为寄存器依赖。
    assign rs1 = inst[19:15];
    assign rs2 = inst[24:20];
    assign rd = inst[11:7];
    assign csr_addr = inst[31:20];
    // 三类操作码都与 funct3 编码一致，仅在对应指令使能有效时使用。
    assign md_op = funct3;
    assign branch_op = funct3;
    assign mem_width = funct3;

    // 先为所有组合输出赋默认值，再按指令覆盖，避免推导出锁存器。
    // 默认关闭访存、写回和控制流操作；未识别或不合法的编码另行置非法标志。
    always @* begin
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;
        imm_type = `IMM_I;
        alu_op = `ALU_ADD;
        alu_src_a = 1'b0;
        alu_src_b = 1'b0;
        is_md = 1'b0;
        is_branch = 1'b0;
        is_jal = 1'b0;
        is_jalr = 1'b0;
        mem_read = 1'b0;
        mem_write = 1'b0;
        reg_write = 1'b0;
        wb_sel = `WB_ALU;
        csr_op = `CSR_NOP;
        csr_imm_en = 1'b0;
        is_ecall = 1'b0;
        is_ebreak = 1'b0;
        is_mret = 1'b0;
        is_sys_inst = 1'b0;
        illegal_inst = 1'b0;

        case (opcode)
            7'b0110111: begin // LUI
                // U 型立即数直接写回，COPYB 忽略 A 输入，因此不读取 rs1。
                imm_type = `IMM_U;
                alu_op = `ALU_COPYB;
                alu_src_b = 1'b1;
                reg_write = 1'b1;
            end
            7'b0010111: begin // AUIPC
                // 使用默认 ADD，计算 PC + U 型立即数并写回 rd。
                imm_type = `IMM_U;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                reg_write = 1'b1;
            end
            7'b1101111: begin // JAL
                // PC + J 型立即数用于目标地址，rd 写入的返回地址另选 PC + 4。
                imm_type = `IMM_J;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                is_jal = 1'b1;
                reg_write = 1'b1;
                wb_sel = `WB_PC4;
            end
            7'b1100111: begin // JALR
                // 目标基址来自 rs1 + I 型立即数，返回地址仍选 PC + 4。
                // 这里只译码；目标 bit 0 清零和对齐检查由执行阶段完成。
                uses_rs1 = 1'b1;
                alu_src_b = 1'b1;
                is_jalr = 1'b1;
                reg_write = 1'b1;
                wb_sel = `WB_PC4;
                illegal_inst = (funct3 != 3'b000);
            end
            7'b1100011: begin // 条件分支
                // 比较逻辑读取 rs1/rs2，ALU 选择 PC + B 型立即数计算目标。
                // branch_op 指定 BEQ/BNE/BLT/BGE/BLTU/BGEU；010、011 为保留编码。
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                imm_type = `IMM_B;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
                is_branch = 1'b1;
                case (funct3)
                    3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111: ;
                    default: illegal_inst = 1'b1;
                endcase
            end
            7'b0000011: begin // Load
                // rs1 + I 型偏移形成地址；写回选择内存数据，宽度和符号由 mem_width 指定。
                // RV32I 只允许 LB/LH/LW/LBU/LHU。
                uses_rs1 = 1'b1;
                alu_src_b = 1'b1;
                mem_read = 1'b1;
                reg_write = 1'b1;
                wb_sel = `WB_MEM;
                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: ;
                    default: illegal_inst = 1'b1;
                endcase
            end
            7'b0100011: begin // Store
                // rs1 用于地址，rs2 提供待写数据；即使 ALU 的 B 端选择立即数，仍需读取 rs2。
                // 只允许 SB/SH/SW，使用 S 型偏移，不写通用寄存器。
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                imm_type = `IMM_S;
                alu_src_b = 1'b1;
                mem_write = 1'b1;
                case (funct3)
                    3'b000, 3'b001, 3'b010: ;
                    default: illegal_inst = 1'b1;
                endcase
            end
            7'b0010011: begin // 立即数 ALU 运算
                // 只读取 rs1；普通算术/逻辑指令的高 12 位均属于立即数。
                // 移位指令例外：inst[24:20] 是 5 位移位量，funct7 必须符合移位编码。
                uses_rs1 = 1'b1;
                alu_src_b = 1'b1;
                reg_write = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b110: alu_op = `ALU_OR;
                    3'b111: alu_op = `ALU_AND;
                    3'b001: begin
                        alu_op = `ALU_SLL;
                        illegal_inst = (funct7 != 7'b0000000);
                    end
                    3'b101: begin
                        case (funct7)
                            7'b0000000: alu_op = `ALU_SRL;
                            7'b0100000: alu_op = `ALU_SRA;
                            default: illegal_inst = 1'b1;
                        endcase
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end
            7'b0110011: begin // 寄存器 ALU 运算及 M 扩展
                // 两个源寄存器都参与运算；先检查 funct7，避免将扩展或保留编码当成基础指令。
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                reg_write = 1'b1;
                case (funct7)
                    7'b0000000: begin
                        case (funct3)
                            3'b000: alu_op = `ALU_ADD;
                            3'b001: alu_op = `ALU_SLL;
                            3'b010: alu_op = `ALU_SLT;
                            3'b011: alu_op = `ALU_SLTU;
                            3'b100: alu_op = `ALU_XOR;
                            3'b101: alu_op = `ALU_SRL;
                            3'b110: alu_op = `ALU_OR;
                            3'b111: alu_op = `ALU_AND;
                            default: illegal_inst = 1'b1;
                        endcase
                    end
                    7'b0100000: begin
                        // 该 funct7 只允许 SUB 和 SRA，其他 funct3 组合非法。
                        case (funct3)
                            3'b000: alu_op = `ALU_SUB;
                            3'b101: alu_op = `ALU_SRA;
                            default: illegal_inst = 1'b1;
                        endcase
                    end
                    7'b0000001: begin
                        // funct3 直接对应 MUL 到 REMU；关闭 M 扩展时统一判为非法。
                        // is_md 选择乘除法结果，写回仍使用 WB_ALU 通路。
                        if (ENABLE_M != 0)
                            is_md = 1'b1;
                        else
                            illegal_inst = 1'b1;
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end
            7'b0001111: begin // FENCE
                // 本项目使用顺序内存模型，FENCE 无需额外操作，保持所有副作用使能关闭。
                // 忽略 FENCE 的保留字段；FENCE.I 及其他 funct3 编码暂不支持。
                illegal_inst = (funct3 != 3'b000);
            end
            7'b1110011: begin // SYSTEM
                case (funct3)
                    3'b000: begin
                        // 系统指令匹配完整 32 位编码，防止接受带有非零 rd/rs1 等字段的非法变体。
                        // EBREAK 用于测试停机；ECALL/MRET 需要 ENABLE_CSR，并参与系统指令串行化。
                        case (inst)
                            32'h00100073: is_ebreak = 1'b1;
                            32'h00000073: begin
                                if (ENABLE_CSR != 0) begin
                                    is_ecall = 1'b1;
                                    is_sys_inst = 1'b1;
                                end else
                                    illegal_inst = 1'b1;
                            end
                            32'h30200073: begin
                                if (ENABLE_CSR != 0) begin
                                    is_mret = 1'b1;
                                    is_sys_inst = 1'b1;
                                end else
                                    illegal_inst = 1'b1;
                            end
                            default: illegal_inst = 1'b1;
                        endcase
                    end
                    3'b001, 3'b010, 3'b011, 3'b101, 3'b110, 3'b111: begin
                        if (ENABLE_CSR != 0) begin
                            // funct3[2] 区分寄存器操作数和 5 位无符号立即数 zimm。
                            // 立即数形式不读 rs1，避免将 zimm 误当成寄存器编号。
                            uses_rs1 = !funct3[2];
                            csr_imm_en = funct3[2];
                            imm_type = funct3[2] ? `IMM_Z : `IMM_I;
                            // 低两位 01/10/11 分别对应 RW/RS/RC，rd 写回 CSR 旧值。
                            // CSR 地址权限、RW 的读屏蔽及 RS/RC 零操作数的写屏蔽由后级处理。
                            csr_op = funct3[1:0];
                            reg_write = 1'b1;
                            wb_sel = `WB_CSR;
                            // 通知流水线控制按系统指令规则排空并串行执行。
                            is_sys_inst = 1'b1;
                        end else
                            illegal_inst = 1'b1;
                    end
                    default: illegal_inst = 1'b1;
                endcase
            end
            default: illegal_inst = 1'b1;
        endcase

        // 非法判定优先于上面的类别译码，撤销已设置的访存、写回、跳转及系统操作使能。
        // 同时取消源寄存器依赖和乘除法请求，避免无效指令触发额外等待。
        // 保留 illegal_inst 供后级生成故障停机标记；其余数据选择信号此时不生效。
        if (illegal_inst) begin
            uses_rs1 = 1'b0;
            uses_rs2 = 1'b0;
            reg_write = 1'b0;
            mem_read = 1'b0;
            mem_write = 1'b0;
            csr_op = `CSR_NOP;
            csr_imm_en = 1'b0;
            is_md = 1'b0;
            is_branch = 1'b0;
            is_jal = 1'b0;
            is_jalr = 1'b0;
            is_ecall = 1'b0;
            is_ebreak = 1'b0;
            is_mret = 1'b0;
            is_sys_inst = 1'b0;
        end
    end

endmodule

`default_nettype wire
