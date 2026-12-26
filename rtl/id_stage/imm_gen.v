// imm_gen.v - immediate expansion.
// Source: docs/Interface.md (v2.3).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module imm_gen (
    input wire [31:0] inst,         // 32 位指令机器码
    input wire [2:0] imm_type,      // 立即数格式选择信号
    output reg [31:0] imm           // 扩展后的 32 位立即数
);

    always @* begin
        case (imm_type)
            `IMM_I: imm = {{20{inst[31]}}, inst[31:20]};
            `IMM_S: imm = {{20{inst[31]}}, inst[31:25], inst[11:7]};
            `IMM_B: imm = {{19{inst[31]}}, inst[31], inst[7],
                           inst[30:25], inst[11:8], 1'b0};
            `IMM_U: imm = {inst[31:12], 12'b0};
            `IMM_J: imm = {{11{inst[31]}}, inst[31], inst[19:12],
                           inst[20], inst[30:21], 1'b0};
            `IMM_Z: imm = {27'b0, inst[19:15]};
            default: imm = 32'b0;
        endcase
    end


endmodule

`default_nettype wire
