// soc_top.v - interface skeleton; NOT implemented.
// Source: docs/Interface.md (v2.2).
// Owner: C. PROVISIONAL board-facing interface; width defaults are illustrative (Basys3-style), not frozen board selection.
`default_nettype none
`include "riscv_defines.vh"

module soc_top #(
    parameter [31:0] RESET_PC = 32'h0000_0000,
    parameter integer ENABLE_FORWARDING = 1,
    parameter integer BPU_MODE = 0,
    parameter integer ENABLE_M = 0,
    parameter integer ENABLE_CSR = 0,
    parameter integer SW_WIDTH = 16,
    parameter integer BTN_WIDTH = 5,
    parameter integer LED_WIDTH = 16,
    parameter integer DIGIT_WIDTH = 4
) (
    input wire clk,
    input wire rst_n,
    input wire [SW_WIDTH-1:0] sw,
    input wire [BTN_WIDTH-1:0] btn,
    output wire [LED_WIDTH-1:0] led,
    output wire [6:0] seg,
    output wire [DIGIT_WIDTH-1:0] an
);

    // TODO: confirm M0 board/clock/reset polarity, memory sizes and map, then instantiate core, BRAM and MMIO.
    // Outputs are intentionally undriven until implementation; this is not a functional model.

endmodule

`default_nettype wire
