// tb_csr_file.v - unit testbench for rtl/backend/csr_file.v.
// Source: docs/Interface.md (v2.3) §4.5. Owner: B.
// 覆盖：CSR 读写/置位/清零、读屏蔽、非法地址与只读 CSR、ECALL/MRET、计数器与 halt 冻结。
`default_nettype none
`include "riscv_defines.vh"

module tb_csr_file;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         ex_valid = 1'b0;
    reg         ex_fire = 1'b0;
    reg  [11:0] csr_addr = 12'd0;
    reg  [1:0]  csr_op = `CSR_NOP;
    reg         csr_re_mask = 1'b0;
    reg         csr_we_mask = 1'b0;
    reg  [31:0] csr_wdata = 32'd0;
    wire [31:0] csr_rdata;
    wire        csr_access_err;
    reg         is_ecall = 1'b0;
    reg         is_mret = 1'b0;
    reg  [31:0] ex_pc = 32'd0;
    reg         wb_inst_retire = 1'b0;
    reg         halt = 1'b0;
    wire [31:0] mtvec_out;
    wire [31:0] mepc_out;

    integer errors = 0;
    integer checks = 0;
    integer i;

    localparam [11:0] MSTATUS  = 12'h300;
    localparam [11:0] MTVEC    = 12'h305;
    localparam [11:0] MEPC     = 12'h341;
    localparam [11:0] MCAUSE   = 12'h342;
    localparam [11:0] MHARTID  = 12'hF14;
    localparam [11:0] MCYCLE   = 12'hB00;
    localparam [11:0] MINSTRET = 12'hB02;
    localparam [11:0] MCYCLEH  = 12'hB80;
    localparam [11:0] MINSTRETH = 12'hB82;

    always #5 clk = ~clk;

    csr_file dut (
        .clk(clk),
        .rst_n(rst_n),
        .ex_valid(ex_valid),
        .ex_fire(ex_fire),
        .csr_addr(csr_addr),
        .csr_op(csr_op),
        .csr_re_mask(csr_re_mask),
        .csr_we_mask(csr_we_mask),
        .csr_wdata(csr_wdata),
        .csr_rdata(csr_rdata),
        .csr_access_err(csr_access_err),
        .is_ecall(is_ecall),
        .is_mret(is_mret),
        .ex_pc(ex_pc),
        .wb_inst_retire(wb_inst_retire),
        .halt(halt),
        .mtvec_out(mtvec_out),
        .mepc_out(mepc_out)
    );

    task do_reset;
        begin
            @(negedge clk);
            rst_n = 1'b0;
            ex_valid = 0; ex_fire = 0; is_ecall = 0; is_mret = 0;
            wb_inst_retire = 0; halt = 0; csr_op = `CSR_NOP;
            csr_re_mask = 0; csr_we_mask = 0; csr_wdata = 0;
            repeat (2) @(posedge clk);
            @(negedge clk); rst_n = 1'b1; #1;
        end
    endtask

    // 组合读：不产生任何写副作用。
    task rd(input [11:0] addr, input [31:0] exp, input exp_err,
            input [8*30-1:0] name);
        begin
            @(negedge clk);
            csr_addr = addr; csr_op = `CSR_RS;
            csr_re_mask = 1'b1; csr_we_mask = 1'b0; csr_wdata = 32'd0;
            ex_valid = 1'b1; ex_fire = 1'b0; is_ecall = 0; is_mret = 0;
            #1;
            checks = checks + 2;
            if (csr_rdata !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s: rdata exp=%08h got=%08h", name, exp, csr_rdata);
            end
            if (csr_access_err !== exp_err) begin
                errors = errors + 1;
                $display("  FAIL %0s: err exp=%b got=%b", name, exp_err, csr_access_err);
            end
        end
    endtask

    // 单拍 CSR 写；同时检查写前旧值与非法标志。
    task wr(input [11:0] addr, input [1:0] op, input [31:0] data,
            input re, input we, input [31:0] exp_old, input exp_err,
            input [8*30-1:0] name);
        begin
            @(negedge clk);
            csr_addr = addr; csr_op = op;
            csr_re_mask = re; csr_we_mask = we; csr_wdata = data;
            ex_valid = 1'b1; ex_fire = 1'b1; is_ecall = 0; is_mret = 0;
            #1;
            checks = checks + 2;
            if (csr_rdata !== exp_old) begin
                errors = errors + 1;
                $display("  FAIL %0s: old exp=%08h got=%08h", name, exp_old, csr_rdata);
            end
            if (csr_access_err !== exp_err) begin
                errors = errors + 1;
                $display("  FAIL %0s: err exp=%b got=%b", name, exp_err, csr_access_err);
            end
            @(posedge clk); #1;
            ex_fire = 1'b0;
        end
    endtask

    // 不检查旧值的写（用于计数器）。
    task wr_nc(input [11:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            csr_addr = addr; csr_op = `CSR_RW;
            csr_re_mask = 1'b1; csr_we_mask = 1'b1; csr_wdata = data;
            ex_valid = 1'b1; ex_fire = 1'b1; is_ecall = 0; is_mret = 0;
            @(posedge clk); #1;
            ex_fire = 1'b0;
        end
    endtask

    initial begin
        #1_000_000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        do_reset;

        // mcycle / minstret 在复位释放后立即检查（下一拍就会开始计数）。
        csr_addr = MCYCLE; csr_op = `CSR_RS; csr_re_mask = 1'b1;
        csr_we_mask = 1'b0; csr_wdata = 32'd0; ex_valid = 1'b1; ex_fire = 1'b0; #1;
        checks = checks + 1;
        if (csr_rdata !== 32'h0) begin
            errors = errors + 1;
            $display("  FAIL reset.mcycle: got=%08h", csr_rdata);
        end
        csr_addr = MINSTRET; #1;
        checks = checks + 1;
        if (csr_rdata !== 32'h0) begin
            errors = errors + 1;
            $display("  FAIL reset.minstret: got=%08h", csr_rdata);
        end

        $display("[1] 复位值");
        rd(MSTATUS, 32'h0000_1800, 0, "reset.mstatus");
        rd(MTVEC,   32'h0, 0, "reset.mtvec");
        rd(MEPC,    32'h0, 0, "reset.mepc");
        rd(MCAUSE,  32'h0, 0, "reset.mcause");
        rd(MHARTID, 32'h0, 0, "reset.mhartid");
        checks = checks + 2;
        if ((mtvec_out !== 32'h0) || (mepc_out !== 32'h0)) begin
            errors = errors + 1;
            $display("  FAIL reset.outputs: mtvec=%08h mepc=%08h", mtvec_out, mepc_out);
        end

        $display("[2] mstatus 写掩码（仅 MIE/MPIE，MPP 固定 M）");
        wr(MSTATUS, `CSR_RW, 32'h0000_0008, 1'b1, 1'b1, 32'h0000_1800, 0, "mstatus.rw.mie");
        rd(MSTATUS, 32'h0000_1808, 0, "mstatus.read.mie");
        wr(MSTATUS, `CSR_RW, 32'hFFFF_FFFF, 1'b1, 1'b1, 32'h0000_1808, 0, "mstatus.rw.all_ones");
        rd(MSTATUS, 32'h0000_1888, 0, "mstatus.read.masked");
        // CSRRW 且 rd = x0：不读出旧值，但仍写入。
        wr(MSTATUS, `CSR_RW, 32'h0000_0000, 1'b0, 1'b1, 32'h0, 0, "mstatus.rw.noread");
        rd(MSTATUS, 32'h0000_1800, 0, "mstatus.read.cleared");

        $display("[3] mtvec / mepc 低两位清零");
        wr(MTVEC, `CSR_RW, 32'h8000_0007, 1'b1, 1'b1, 32'h0, 0, "mtvec.write");
        rd(MTVEC, 32'h8000_0004, 0, "mtvec.read");
        wr(MEPC, `CSR_RW, 32'h1234_5677, 1'b1, 1'b1, 32'h0, 0, "mepc.write");
        rd(MEPC, 32'h1234_5674, 0, "mepc.read");

        $display("[4] CSRRS / CSRRC（mcause）");
        wr(MCAUSE, `CSR_RW, 32'h0000_000B, 1'b1, 1'b1, 32'h0, 0, "mcause.rw");
        wr(MCAUSE, `CSR_RS, 32'h0000_0010, 1'b1, 1'b1, 32'h0000_000B, 0, "mcause.rs");
        rd(MCAUSE, 32'h0000_001B, 0, "mcause.rs.read");
        wr(MCAUSE, `CSR_RC, 32'h0000_0008, 1'b1, 1'b1, 32'h0000_001B, 0, "mcause.rc");
        rd(MCAUSE, 32'h0000_0013, 0, "mcause.rc.read");
        // rs1 = 0：CSRRS 只读不写。
        wr(MCAUSE, `CSR_RS, 32'hFFFF_FFFF, 1'b1, 1'b0, 32'h0000_0013, 0, "mcause.rs.noread");
        rd(MCAUSE, 32'h0000_0013, 0, "mcause.rs.noread.read");

        $display("[5] mhartid 只读与非法 CSR");
        rd(MHARTID, 32'h0, 0, "mhartid.read");
        wr(MHARTID, `CSR_RW, 32'h0, 1'b1, 1'b1, 32'h0, 1, "mhartid.write_err");
        wr(MHARTID, `CSR_RS, 32'h0, 1'b1, 1'b0, 32'h0, 0, "mhartid.read_only_ok");
        rd(12'h7C0, 32'h0, 1, "csr.unimplemented");
        wr(12'h7C0, `CSR_RW, 32'h0, 1'b1, 1'b1, 32'h0, 1, "csr.unimplemented.write");

        // csr_access_err 只与 ex_valid 相关。
        @(negedge clk);
        csr_addr = 12'h7C0; csr_op = `CSR_RW; csr_we_mask = 1'b1;
        ex_valid = 1'b0; ex_fire = 1'b0; #1;
        checks = checks + 1;
        if (csr_access_err !== 1'b0) begin
            errors = errors + 1;
            $display("  FAIL err.ex_valid0: got=%b", csr_access_err);
        end
        ex_valid = 1'b1; #1;
        checks = checks + 1;
        if (csr_access_err !== 1'b1) begin
            errors = errors + 1;
            $display("  FAIL err.ex_valid1: got=%b", csr_access_err);
        end

        $display("[6] ECALL / MRET");
        wr(MSTATUS, `CSR_RW, 32'h0000_0008, 1'b1, 1'b1, 32'h0000_1800, 0, "ecall.setup.mie");
        @(negedge clk);
        is_ecall = 1'b1; ex_fire = 1'b1; ex_pc = 32'h1234_5678;
        csr_op = `CSR_NOP; ex_valid = 1'b1;
        @(posedge clk); #1;
        is_ecall = 1'b0; ex_fire = 1'b0;
        rd(MEPC, 32'h1234_5678, 0, "ecall.mepc");
        rd(MCAUSE, 32'd11, 0, "ecall.mcause");
        rd(MSTATUS, 32'h0000_1880, 0, "ecall.mstatus");

        @(negedge clk);
        is_mret = 1'b1; ex_fire = 1'b1;
        @(posedge clk); #1;
        is_mret = 1'b0; ex_fire = 1'b0;
        rd(MSTATUS, 32'h0000_1888, 0, "mret.mstatus");
        rd(MEPC, 32'h1234_5678, 0, "mret.mepc_keep");

        $display("[7] mcycle 计数与写入优先");
        wr_nc(MCYCLE, 32'd0);
        repeat (5) @(posedge clk);
        #1;
        checks = checks + 1;
        if (csr_rdata !== 32'd5) begin
            // 读端口当前指向 MCYCLE
            errors = errors + 1;
            $display("  FAIL mcycle.count: exp=5 got=%0d", csr_rdata);
        end
        wr_nc(MCYCLE, 32'h0000_1000);
        checks = checks + 1;
        if (csr_rdata !== 32'h0000_1000) begin
            errors = errors + 1;
            $display("  FAIL mcycle.write_priority: exp=1000 got=%08h", csr_rdata);
        end

        $display("[8] mcycleh 与进位");
        wr_nc(MCYCLEH, 32'd0);
        wr_nc(MCYCLE, 32'hFFFF_FFFF);
        checks = checks + 1;
        if (csr_rdata !== 32'hFFFF_FFFF) begin
            errors = errors + 1;
            $display("  FAIL mcycle.low_max: got=%08h", csr_rdata);
        end
        @(posedge clk); #1;
        checks = checks + 2;
        if (csr_rdata !== 32'h0) begin
            errors = errors + 1;
            $display("  FAIL mcycle.wrap_low: got=%08h", csr_rdata);
        end
        csr_addr = MCYCLEH; #1;
        if (csr_rdata !== 32'h1) begin
            errors = errors + 1;
            $display("  FAIL mcycle.wrap_high: got=%08h", csr_rdata);
        end

        $display("[9] minstret 退休计数与 halt 冻结");
        wr_nc(MINSTRET, 32'd0);
        @(negedge clk); wb_inst_retire = 1'b1;
        repeat (3) @(posedge clk);
        #1;
        wb_inst_retire = 1'b0;
        checks = checks + 1;
        if (csr_rdata !== 32'd3) begin
            errors = errors + 1;
            $display("  FAIL minstret.count: exp=3 got=%0d", csr_rdata);
        end

        @(negedge clk); halt = 1'b1;
        repeat (5) @(posedge clk);
        #1;
        checks = checks + 1;
        if (csr_rdata !== 32'd3) begin
            errors = errors + 1;
            $display("  FAIL minstret.halt_freeze: got=%0d", csr_rdata);
        end
        // halt 期间即使有退休脉冲也不计数。
        @(negedge clk); wb_inst_retire = 1'b1;
        repeat (2) @(posedge clk);
        #1;
        wb_inst_retire = 1'b0;
        checks = checks + 1;
        if (csr_rdata !== 32'd3) begin
            errors = errors + 1;
            $display("  FAIL minstret.halt_retire: got=%0d", csr_rdata);
        end
        @(negedge clk); halt = 1'b0;

        $display("[10] 复位清空状态");
        do_reset;
        csr_addr = MCYCLE; csr_op = `CSR_RS; csr_re_mask = 1'b1;
        csr_we_mask = 1'b0; csr_wdata = 32'd0; ex_valid = 1'b1; ex_fire = 1'b0; #1;
        checks = checks + 1;
        if (csr_rdata !== 32'h0) begin
            errors = errors + 1;
            $display("  FAIL reset2.mcycle: got=%08h", csr_rdata);
        end
        csr_addr = MINSTRET; #1;
        checks = checks + 1;
        if (csr_rdata !== 32'h0) begin
            errors = errors + 1;
            $display("  FAIL reset2.minstret: got=%08h", csr_rdata);
        end
        rd(MSTATUS, 32'h0000_1800, 0, "reset2.mstatus");
        rd(MCAUSE, 32'h0, 0, "reset2.mcause");
        rd(MEPC, 32'h0, 0, "reset2.mepc");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
