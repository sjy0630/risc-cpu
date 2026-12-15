// alu.v - RV32I 整数算术逻辑单元（纯组合）。
// Source: docs/Interface.md (v2.3) §4.1. Owner: B.
// 条件分支比较由 branch_resolve.v 完成，本模块只做数据运算。
`default_nettype none
`include "riscv_defines.vh"

module alu (
    input  wire [31:0] src_a,      // 操作数 A
    input  wire [31:0] src_b,      // 操作数 B
    input  wire [3:0]  alu_op,     // ALU 运算控制码
    output reg  [31:0] alu_result  // 32 位计算结果
);

    // RV32I 移位量只取低 5 位；SLL/SRL/SRA 均按此截断。
    wire [4:0] shamt = src_b[4:0];

    // 默认输出 0，覆盖全部合法编码；非法 alu_op 不会写回（译码器已判非法）。
    always @* begin
        case (alu_op)
            `ALU_ADD:   alu_result = src_a + src_b;
            `ALU_SUB:   alu_result = src_a - src_b;
            `ALU_SLL:   alu_result = src_a << shamt;
            `ALU_SLT:   alu_result = ($signed(src_a) < $signed(src_b)) ? 32'd1 : 32'd0;
            `ALU_SLTU:  alu_result = (src_a < src_b) ? 32'd1 : 32'd0;
            `ALU_XOR:   alu_result = src_a ^ src_b;
            `ALU_SRL:   alu_result = src_a >> shamt;
            `ALU_SRA:   alu_result = $signed(src_a) >>> shamt;
            `ALU_OR:    alu_result = src_a | src_b;
            `ALU_AND:   alu_result = src_a & src_b;
            `ALU_COPYB: alu_result = src_b;   // LUI：直接透传 U 型立即数
            default:    alu_result = 32'd0;
        endcase
    end

endmodule

`default_nettype wire
