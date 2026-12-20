// tb_wb_stage.v - unit testbench for rtl/wb_stage/wb_stage.v.
// Source: docs/Interface.md (v2.3) §5.1. Checks writeback data select, retire and GPR write enable.
`default_nettype none
`include "riscv_defines.vh"

module tb_wb_stage;

    reg        rst_n = 1'b0, halt = 1'b0;
    reg        wb_valid = 1'b0, wb_reg_write = 1'b0;
    reg [31:0] wb_alu_result = 32'd0, wb_load_data = 32'd0;
    reg [31:0] wb_pc_plus4 = 32'd0, wb_csr_rdata = 32'd0;
    reg [4:0]  wb_rd = 5'd0;
    reg [1:0]  wb_sel = `WB_ALU;
    reg [2:0]  wb_stop_reason = `STOP_NONE;

    wire        wb_inst_retire, wb_we;
    wire [31:0] wb_data;

    wb_stage dut (
        .rst_n(rst_n), .halt(halt),
        .wb_valid(wb_valid),
        .wb_alu_result(wb_alu_result), .wb_load_data(wb_load_data),
        .wb_pc_plus4(wb_pc_plus4), .wb_csr_rdata(wb_csr_rdata),
        .wb_rd(wb_rd), .wb_reg_write(wb_reg_write),
        .wb_sel(wb_sel), .wb_stop_reason(wb_stop_reason),
        .wb_inst_retire(wb_inst_retire), .wb_we(wb_we), .wb_data(wb_data)
    );

    integer errors = 0;
    integer checks = 0;
    integer k;

    task chk(input [31:0] got, input [31:0] exp, input [8*30-1:0] name);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s exp=%0h got=%0h", name, exp, got);
            end
        end
    endtask

    task setv(input r, input h, input v, input rw, input [4:0] rd_i,
              input [1:0] sel_i, input [2:0] stop_i);
        begin
            rst_n = r; halt = h; wb_valid = v; wb_reg_write = rw;
            wb_rd = rd_i; wb_sel = sel_i; wb_stop_reason = stop_i;
            #1;
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        wb_alu_result = 32'hAAAA_0001;
        wb_load_data  = 32'hBBBB_0002;
        wb_pc_plus4   = 32'hCCCC_0003;
        wb_csr_rdata  = 32'hDDDD_0004;

        $display("[1] wb_data select");
        rst_n = 1'b1; halt = 1'b0; wb_valid = 1'b1; wb_reg_write = 1'b1;
        wb_rd = 5'd3; wb_stop_reason = `STOP_NONE;
        wb_sel = `WB_ALU; #1; chk(wb_data, 32'hAAAA_0001, "sel.alu");
        wb_sel = `WB_MEM; #1; chk(wb_data, 32'hBBBB_0002, "sel.mem");
        wb_sel = `WB_PC4; #1; chk(wb_data, 32'hCCCC_0003, "sel.pc4");
        wb_sel = `WB_CSR; #1; chk(wb_data, 32'hDDDD_0004, "sel.csr");

        $display("[2] retire / we normal and gating");
        setv(1'b1, 1'b0, 1'b1, 1'b1, 5'd3, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 1, "ret.normal");
        chk(wb_we, 1, "we.normal");
        setv(1'b0, 1'b0, 1'b1, 1'b1, 5'd3, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 0, "ret.rst_n");
        chk(wb_we, 0, "we.rst_n");
        setv(1'b1, 1'b1, 1'b1, 1'b1, 5'd3, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 0, "ret.halt");
        chk(wb_we, 0, "we.halt");
        setv(1'b1, 1'b0, 1'b0, 1'b1, 5'd3, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 0, "ret.invalid");
        chk(wb_we, 0, "we.invalid");

        $display("[3] rd / reg_write gating");
        setv(1'b1, 1'b0, 1'b1, 1'b1, 5'd0, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 1, "ret.rd0");
        chk(wb_we, 0, "we.rd0");
        setv(1'b1, 1'b0, 1'b1, 1'b0, 5'd3, `WB_ALU, `STOP_NONE);
        chk(wb_inst_retire, 1, "ret.nowrite");
        chk(wb_we, 0, "we.nowrite");

        $display("[4] stop_reason gating");
        for (k = 0; k < 8; k = k + 1) begin
            setv(1'b1, 1'b0, 1'b1, 1'b1, 5'd3, `WB_ALU, k[2:0]);
            chk(wb_inst_retire, (k == 0), "ret.stop_reason");
            chk(wb_we, (k == 0), "we.stop_reason");
        end

        $display("[5] combined gating and data independence");
        setv(1'b1, 1'b1, 1'b1, 1'b1, 5'd3, `WB_ALU, `STOP_EBREAK);
        chk(wb_inst_retire, 0, "ret.halt_stop");
        chk(wb_we, 0, "we.halt_stop");
        setv(1'b0, 1'b0, 1'b1, 1'b1, 5'd0, `WB_ALU, `STOP_EBREAK);
        chk(wb_inst_retire, 0, "ret.rst_stop");
        chk(wb_we, 0, "we.rst_stop");
        // wb_data 是纯组合选择，不受控制信号影响
        rst_n = 1'b0; halt = 1'b1; wb_valid = 1'b0;
        wb_sel = `WB_PC4; wb_pc_plus4 = 32'h1234_5678; #1;
        chk(wb_data, 32'h1234_5678, "data.independent");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
