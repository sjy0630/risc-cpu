// imm_gen.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module imm_gen (
    input wire [31:0] inst, // 32 位指令机器码
    input wire [2:0] imm_type, // 立即数格式选择信号
    output wire [31:0] imm_out // 扩展后的 32 位立即数
);

    // TODO: implement I/S/B/U/J/Z immediate expansion.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
