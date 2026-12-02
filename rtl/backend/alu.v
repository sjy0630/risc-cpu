// alu.v - 算术逻辑单元接口骨架（Interface v2.3，负责人：B）
`default_nettype none
`include "riscv_defines.vh"

module alu (
    input  wire [31:0] src_a,      // 操作数 A
    input  wire [31:0] src_b,      // 操作数 B
    input  wire [3:0]  alu_op,     // ALU 运算控制码
    output wire [31:0] alu_result  // 32 位计算结果
);

    // TODO: 实现 RV32I 算术、逻辑、移位、比较与 COPYB 运算

endmodule

`default_nettype wire
