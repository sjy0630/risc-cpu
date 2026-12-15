// stop_control.v - EX 检出停机后停止取指，较老指令排空，WB 确认停机。
// Source: docs/Interface.md (v2.3).
`default_nettype none
`include "riscv_defines.vh"

module stop_control (
    input  wire        clk, rst_n,
    input  wire        ex_valid, ex_md_wait,
    input  wire [2:0]  ex_stop_reason,
    input  wire        wb_valid,
    input  wire [2:0]  wb_stop_reason,
    input  wire [31:0] wb_pc,
    output wire        ex_fire, ex_stop, stop_fetch,
    output reg         stop_pending, halt,
    output reg  [2:0]  halt_reason,
    output reg  [31:0] halt_pc
);

    wire ready = rst_n && ex_valid && !ex_md_wait && !stop_pending;
    assign ex_fire = ready && (ex_stop_reason == `STOP_NONE);
    assign ex_stop = ready && (ex_stop_reason != `STOP_NONE);
    assign stop_fetch = stop_pending || ex_stop;

    always @(posedge clk) begin
        if (!rst_n) begin
            stop_pending <= 1'b0;
            halt <= 1'b0;
            halt_reason <= `STOP_NONE;
            halt_pc <= 32'd0;
        end else begin
            if (ex_stop)
                stop_pending <= 1'b1;
            if (!halt && wb_valid && wb_stop_reason != `STOP_NONE) begin
                halt <= 1'b1;
                halt_reason <= wb_stop_reason;
                halt_pc <= wb_pc;
            end
        end
    end
endmodule

`default_nettype wire
