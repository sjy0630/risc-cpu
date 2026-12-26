// regfile.v - 32 GPRs with same-cycle write bypass.
// Source: docs/Interface.md (v2.3).
// Owner: A.
`default_nettype none
`include "riscv_defines.vh"

module regfile (
    input wire clk,             // 全局时钟（上升沿写入）
    input wire rst_n,           // 全局复位
    input wire [4:0] raddr1,    // 读端口 1 地址 (rs1)
    input wire [4:0] raddr2,    // 读端口 2 地址 (rs2)
    output wire [31:0] rdata1,  // 读端口 1 数据（若 we && waddr == raddr1 && waddr != 0，直通 wdata）
    output wire [31:0] rdata2,  // 读端口 2 数据（若 we && waddr == raddr2 && waddr != 0，直通 wdata）
    input wire we,              // 写使能（受 wb_valid && wb_reg_write 门控）
    input wire [4:0] waddr,     // 写地址 (rd)
    input wire [31:0] wdata     // 写数据 (wb_write_data)
);

    reg [31:0] regs [0:31];
    integer i;

    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 32; i = i + 1)
                regs[i] <= 32'b0;
        end else if (we && waddr != 5'd0) begin
            regs[waddr] <= wdata;
        end
    end

    assign rdata1 = (raddr1 == 5'd0) ? 32'b0 :
                    (we && waddr == raddr1) ? wdata : regs[raddr1];
    assign rdata2 = (raddr2 == 5'd0) ? 32'b0 :
                    (we && waddr == raddr2) ? wdata : regs[raddr2];

endmodule

`default_nettype wire
