// regfile.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module regfile (
    input wire clk, // 全局时钟（上升沿写入）
    input wire rst_n, // 全局复位
    input wire [4:0] raddr1, // 读端口 1 地址 (rs1)
    input wire [4:0] raddr2, // 读端口 2 地址 (rs2)
    output wire [31:0] rdata1, // 读端口 1 数据（若 we && waddr == raddr1 && waddr != 0，直通 wdata）
    output wire [31:0] rdata2, // 读端口 2 数据（若 we && waddr == raddr2 && waddr != 0，直通 wdata）
    input wire we, // 写使能（受 wb_valid && wb_reg_write 门控）
    input wire [4:0] waddr, // 写地址 (rd)
    input wire [31:0] wdata // 写数据 (wb_write_data)
);

    // TODO: implement 32 GPRs, x0, synchronous write and same-cycle bypass.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
