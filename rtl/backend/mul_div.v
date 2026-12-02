// mul_div.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module mul_div (
    input wire clk, // 全局时钟
    input wire rst_n, // 全局复位
    input wire start, // rst_n && ex_valid && ex_is_md && !busy && !done && !stop_pending；空闲边沿接受一次
    input wire [2:0] md_op, // 乘除法操作码 (MD_MUL ~ MD_REMU)
    input wire [31:0] src_a, // 被乘数 / 被除数（前递后）
    input wire [31:0] src_b, // 乘数 / 除数（前递后）
    output wire busy, // 已接受请求且运算尚未结束；不直接作为流水线阻塞条件
    output wire done, // 运算完成脉冲（拉高 1 拍，指示 result 有效并解除阻塞）
    output wire [31:0] result // 32 位乘除法结果（严格符合 RISC-V 除零与有符号溢出规范）
);

    // TODO: implement start/busy/done handshake and all M operations.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
