// lsu_align.v - 访存对齐检查（EX）与字节对齐扩展（MEM）接口骨架（Interface v2.3，负责人：B）
`default_nettype none
`include "riscv_defines.vh"

// EX 阶段：自然对齐检查（组合逻辑，结果用于阻断非法访存并触发停机）
module lsu_addr_check (
    input  wire [1:0] addr_low2,      // 访存地址最低 2 位 (addr[1:0])
    input  wire       mem_read,       // 读使能
    input  wire       mem_write,      // 写使能
    input  wire [2:0] mem_width,      // 访存宽度控制 (funct3)
    output wire       misaligned_err  // 半字访问 addr[0]!=0 或字访问 addr[1:0]!=0
);

    // TODO: 实现半字/字自然对齐检查

endmodule

// MEM 阶段：Store 字节写掩码/数据移位对齐 & Load 数据截取扩展（组合逻辑）
module lsu_align (
    input  wire [1:0]  addr_low2,     // 访存地址最低 2 位 (addr[1:0])
    input  wire        mem_write,     // 写使能
    input  wire [2:0]  mem_width,     // 访存宽度与符号扩展控制 (funct3)
    input  wire [31:0] store_data_in, // 前递后的 Store 写数据 (rs2)
    output wire [3:0]  dmem_we,       // 字节写掩码（非 Store 时为 0，顶层再行门控）
    output wire [31:0] dmem_wdata,    // 按字节位置移位对齐后的 32 位写数据
    input  wire [31:0] dmem_rdata,    // 从 DMEM 读回的 32 位原始整字
    output wire [31:0] load_data_out  // 截取并完成符号/零扩展后的 32 位 Load 结果
);

    // TODO: 实现 byte lane 移位、写掩码生成与符号/零扩展

endmodule

`default_nettype wire
