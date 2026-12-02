// alu.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module alu (
    input wire [31:0] src_a, // 操作数 A
    input wire [31:0] src_b, // 操作数 B
    input wire [3:0] alu_op, // ALU 运算控制码
    input wire [2:0] branch_op, // 分支比较条件 (funct3)
    output wire [31:0] alu_result, // 32 位计算结果
    output wire branch_cond_true // 条件分支比较是否成立
);

    // TODO: implement integer ALU operations and signed/unsigned branch comparisons.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
