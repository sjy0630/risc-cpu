// wb_stage.v - 选择写回数据，区分指令退休与实际写 GPR。
// Source: docs/Interface.md (v2.3).
`default_nettype none
`include "riscv_defines.vh"

module wb_stage (
    input wire rst_n, halt,
    input  wire        wb_valid,
    input  wire [31:0] wb_alu_result, wb_load_data, wb_pc_plus4, wb_csr_rdata,
    input  wire [4:0]  wb_rd,
    input  wire        wb_reg_write,
    input  wire [1:0]  wb_sel,
    input  wire [2:0]  wb_stop_reason,
    output wire wb_inst_retire, wb_we,
    output reg [31:0] wb_data
);

    always @* begin
        case (wb_sel)
            `WB_ALU: wb_data = wb_alu_result;
            `WB_MEM: wb_data = wb_load_data;
            `WB_PC4: wb_data = wb_pc_plus4;
            `WB_CSR: wb_data = wb_csr_rdata;
            default: wb_data = 32'd0;
        endcase
    end

    assign wb_inst_retire = rst_n && wb_valid && !halt && (wb_stop_reason == `STOP_NONE);
    assign wb_we = wb_inst_retire && wb_reg_write && (wb_rd != 5'd0);
endmodule

`default_nettype wire
