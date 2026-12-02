// lsu_align.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module lsu_align (
    input wire [1:0] addr_low2, // 访存物理地址最低 2 位 (addr[1:0])
    input wire mem_read, // 读使能
    input wire mem_write, // 写使能
    input wire [2:0] mem_width, // 访存宽度与符号扩展控制 (funct3)
    output wire misaligned_err, // 有效半字访问 addr[0]!=0 或字访问 addr[1:0]!=0
    input wire [31:0] store_data_in, // 经过前递后的写数据 (rs2_data)
    output wire [3:0] dmem_we, // 字节写掩码；非对齐或非 Store 时为 0，顶层再次门控
    output wire [31:0] dmem_wdata, // 按字节位置移位对齐后的 32 位写入数据
    input wire [31:0] dmem_rdata, // 从 DMEM 读出的 32 位原始整字
    output wire [31:0] load_data_out // 截取并完成符号/零扩展后的 32 位最终读取结果
);

    // TODO: implement byte lanes, sign/zero extension and misalignment detection.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
