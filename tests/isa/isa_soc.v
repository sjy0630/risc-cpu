// Run one image pair in the real SoC. One simulator process per test resets BRAM.
// BPU 选择分支预测配置；ENABLE_M/ISA_M 打开 M 扩展。
// 性能计数器在停机时随汇总行一起打印，供 scripts/run_perf.py 解析。
// +expected/+smoke/+check_io/+wave/+trace_wb 都有同名文件回退（XSim 直接运行时不传 plusarg）。
`default_nettype none
`include "riscv_defines.vh"
`ifndef ISA_BPU
`define ISA_BPU 0
`endif
`ifdef ISA_M
`define ISA_M_VAL 1
`else
`define ISA_M_VAL 0
`endif
module isa_soc #(
    parameter integer BPU = `ISA_BPU,
    parameter integer ENABLE_M = `ISA_M_VAL
);
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    soc_top #(.IMEM_FILE("imem.hex"), .DMEM_FILE("dmem.hex"),
              .BPU_MODE(BPU), .ENABLE_M(ENABLE_M)
    ) dut (.clk(clk), .rst(rst), .sw(16'b0), .btn(4'b0),
           .led(), .seg(), .an(), .dp());

    integer cycles = 0;
    integer retired = 0;
    // 性能统计：已结算控制流、预测命中、重定向与分类停顿。
    integer ctrl = 0, pred_ok = 0, redirects = 0;
    integer stalls = 0, stall_md = 0, stall_sys = 0, stall_struct = 0, stall_raw = 0;

    reg [31:0] expected;
    reg [31:0] last_pc = 0;
    reg [31:0] a0 = 0;
    reg wrote_a0 = 0, wrote_signature = 0;
    reg [31:0] signature = 0;
    reg smoke_mode = 0, check_io_mode = 0, wave_mode = 0, trace_wb_mode = 0;
    integer exp_fd, flag_fd;
    initial begin
        // 优先使用 plusarg；否则读取同名 flag 文件，方便 XSim 与自定义脚本。
        smoke_mode = $test$plusargs("smoke");
        check_io_mode = $test$plusargs("check_io");
        wave_mode = $test$plusargs("wave");
        trace_wb_mode = $test$plusargs("trace_wb");
        if (!smoke_mode) begin
            flag_fd = $fopen("smoke.flag", "r");
            if (flag_fd != 0) begin smoke_mode = 1; $fclose(flag_fd); end
        end
        if (!check_io_mode) begin
            flag_fd = $fopen("check_io.flag", "r");
            if (flag_fd != 0) begin check_io_mode = 1; $fclose(flag_fd); end
        end
        if (!wave_mode) begin
            flag_fd = $fopen("wave.flag", "r");
            if (flag_fd != 0) begin wave_mode = 1; $fclose(flag_fd); end
        end
        if (!trace_wb_mode) begin
            flag_fd = $fopen("trace_wb.flag", "r");
            if (flag_fd != 0) begin trace_wb_mode = 1; $fclose(flag_fd); end
        end
        // 优先使用 +expected=<hex>；没有时读取 expected.hex。
        if (!$value$plusargs("expected=%h", expected)) begin
            exp_fd = $fopen("expected.hex", "r");
            if (exp_fd == 0 || $fscanf(exp_fd, "%h", expected) != 1) begin
                $display("TB FAIL missing expected value");
                $finish;
            end
        end
        if (wave_mode) begin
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
            if (trace_wb_mode && dut.u_cpu.debug_wb_rf_we)
                $display("WB %h %h %h", dut.u_cpu.debug_wb_pc,
                         dut.u_cpu.debug_wb_rf_wnum, dut.u_cpu.debug_wb_rf_wdata);
            last_pc <= dut.u_cpu.debug_wb_pc;
            if (dut.u_cpu.debug_wb_rf_we && dut.u_cpu.debug_wb_rf_wnum == 10) begin
                a0 <= dut.u_cpu.debug_wb_rf_wdata;
                wrote_a0 <= 1;
            end
        end
        // 已结算 branch/jal/jalr：ex_bpu_update_en 只在这类指令的 ex_fire 拍为 1。
        if (dut.u_cpu.ex_bpu_update_en) begin
            ctrl <= ctrl + 1;
            if (!dut.u_cpu.ex_redirect_en)
                pred_ok <= pred_ok + 1;
        end
        if (dut.u_cpu.ex_redirect_en)
            redirects <= redirects + 1;
        // stall_id 为 1 时按 hazard_unit 的优先级归类，避免重复计数。
        if (dut.u_cpu.stall_id) begin
            stalls <= stalls + 1;
            if (dut.u_cpu.ex_md_wait)
                stall_md <= stall_md + 1;
            else if (dut.u_cpu.u_hazard.system_hazard)
                stall_sys <= stall_sys + 1;
            else if (dut.u_cpu.u_hazard.structural_hazard)
                stall_struct <= stall_struct + 1;
            else if (dut.u_cpu.u_hazard.data_hazard)
                stall_raw <= stall_raw + 1;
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
            $display("pc=%h reason=%d cycles=%d retired=%d ctrl=%0d pred_ok=%0d redirects=%0d stalls=%0d stall_md=%0d stall_sys=%0d stall_struct=%0d stall_raw=%0d a0=%h signature=%h",
                     dut.u_cpu.halt_pc, dut.u_cpu.halt_reason, cycles, retired,
                     ctrl, pred_ok, redirects, stalls, stall_md, stall_sys,
                     stall_struct, stall_raw, a0, signature);
            if (dut.u_cpu.halt_reason !== `STOP_EBREAK || retired == 0)
                $display("TB FAIL bad halt");
            else if (smoke_mode ?
                     (!wrote_signature || signature !== expected) :
                     (!wrote_a0 || a0 !== expected))
                $display("TB FAIL expected=%h", expected);
            else if (check_io_mode &&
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
