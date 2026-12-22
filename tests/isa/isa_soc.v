// Run one image pair in the real SoC. One simulator process per test resets BRAM.
`default_nettype none
`include "riscv_defines.vh"
module isa_soc;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    soc_top #(.IMEM_FILE("imem.hex"), .DMEM_FILE("dmem.hex"),
`ifdef ISA_M
              .ENABLE_M(1)
`else
              .ENABLE_M(0)
`endif
    ) dut (.clk(clk), .rst(rst), .sw(16'b0), .btn(4'b0),
           .led(), .seg(), .an(), .dp());

    integer cycles = 0;
    integer retired = 0;
    reg [31:0] expected;
    reg [31:0] last_pc = 0;
    reg [31:0] a0 = 0;
    reg wrote_a0 = 0, wrote_signature = 0;
    reg [31:0] signature = 0;
    initial begin
        if (!$value$plusargs("expected=%h", expected)) begin
            $display("TB FAIL missing expected value");
            $finish;
        end
        if ($test$plusargs("wave")) begin
            $dumpfile("trace.vcd");
            $dumpvars(0, isa_soc);
        end
        repeat (5) @(negedge clk);
        rst = 0;
    end

    always @(posedge clk) if (dut.rst_n && !dut.u_cpu.halt) begin
        cycles <= cycles + 1;
        if (dut.u_cpu.debug_wb_valid) begin
            retired <= retired + 1;
            if ($test$plusargs("trace_pc"))
                $display("PC %h", dut.u_cpu.debug_wb_pc);
            if ($test$plusargs("trace_wb") && dut.u_cpu.debug_wb_rf_we)
                $display("WB %h %h %h", dut.u_cpu.debug_wb_pc,
                         dut.u_cpu.debug_wb_rf_wnum, dut.u_cpu.debug_wb_rf_wdata);
            last_pc <= dut.u_cpu.debug_wb_pc;
            if (dut.u_cpu.debug_wb_rf_we && dut.u_cpu.debug_wb_rf_wnum == 10) begin
                a0 <= dut.u_cpu.debug_wb_rf_wdata;
                wrote_a0 <= 1;
            end
        end
        if ($test$plusargs("trace_mem") && (|dut.dmem_we))
            $display("MEM %h %h %h", dut.dmem_addr, dut.dmem_we, dut.dmem_wdata);
        if (dut.dmem_we == 4'hf && dut.dmem_addr == 32'h3004) begin
            signature <= dut.dmem_wdata;
            wrote_signature <= 1;
        end
        if (|dut.dmem_we && (dut.dmem_re || dut.dmem_addr !== dut.dmem_st_addr)) begin
            $display("TB FAIL invalid store at %h", dut.dmem_addr);
            $finish;
        end
    end

    always @(negedge clk) if (dut.rst_n) begin
        if (dut.u_cpu.halt) begin
            $display("pc=%h reason=%d cycles=%d retired=%d a0=%h signature=%h",
                     dut.u_cpu.halt_pc, dut.u_cpu.halt_reason, cycles, retired, a0, signature);
            if (dut.u_cpu.halt_reason !== `STOP_EBREAK || retired == 0)
                $display("TB FAIL bad halt");
            else if ($test$plusargs("smoke") ?
                     (!wrote_signature || signature !== expected) :
                     (!wrote_a0 || a0 !== expected))
                $display("TB FAIL expected=%h", expected);
            else if ($test$plusargs("check_io") &&
                     (dut.led !== expected[15:0] || dut.seg_val !== expected[15:0]))
                $display("TB FAIL data MMIO");
            else $display("TB PASS");
            $finish;
        end else if (cycles >= 100000) begin
            $display("TB TIMEOUT last retired PC=%h retired=%d", last_pc, retired);
            $finish;
        end
    end
endmodule
`default_nettype wire
