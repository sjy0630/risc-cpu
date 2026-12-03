// soc_top.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.3).
// Owner: C. 板级顶层空壳，默认位宽按 Basys3 风格预留，板级端口与 Basys3 XDC 对齐。
`default_nettype none
`include "riscv_defines.vh"

module soc_top #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer ENABLE_FORWARDING = 1,
    parameter integer BPU_MODE = 0,
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0,
    parameter integer SW_WIDTH = 16,
    parameter integer BTN_WIDTH = 4,
    parameter integer LED_WIDTH = 16,
    parameter integer DIGIT_WIDTH = 4
) (
    input wire clk,
    input wire rst, // BTNC, active high
    input wire [SW_WIDTH-1:0] sw,
    input wire [BTN_WIDTH-1:0] btn,
    output wire [LED_WIDTH-1:0] led,
    output wire [6:0] seg,
    output wire [DIGIT_WIDTH-1:0] an,
    output wire dp
);

    // Synchronize the board reset; the core continues to use active-low rst_n.
    (* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], rst};
    end
    wire rst_n = ~rst_sync[1];

    assign dp = 1'b1; // Basys3 decimal point is active low.

    // TODO: confirm memory sizes and map, then instantiate core, BRAM and MMIO.

endmodule

`default_nettype wire
