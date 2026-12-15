// tb_lsu_align.v - unit testbench for rtl/backend/lsu_align.v
// (lsu_addr_check in EX + lsu_align in MEM).
// Source: docs/Interface.md (v2.3) §4.4. Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module tb_lsu_align;

    // ---- DUT 1: lsu_addr_check ----
    reg  [1:0] ac_low2;
    reg        ac_re, ac_we;
    reg  [2:0] ac_width;
    wire       ac_err;

    // ---- DUT 2: lsu_align ----
    reg  [1:0]  al_low2;
    reg         al_we;
    reg  [2:0]  al_width;
    reg  [31:0] al_store;
    wire [3:0]  al_dmem_we;
    wire [31:0] al_dmem_wdata;
    reg  [31:0] al_rdata;
    wire [31:0] al_load;

    integer errors = 0;
    integer checks = 0;

    lsu_addr_check u_check (
        .addr_low2(ac_low2),
        .mem_read(ac_re),
        .mem_write(ac_we),
        .mem_width(ac_width),
        .misaligned_err(ac_err)
    );

    lsu_align u_align (
        .addr_low2(al_low2),
        .mem_write(al_we),
        .mem_width(al_width),
        .store_data_in(al_store),
        .dmem_we(al_dmem_we),
        .dmem_wdata(al_dmem_wdata),
        .dmem_rdata(al_rdata),
        .load_data_out(al_load)
    );

    task chk_addr(input [1:0] low, input re, input we, input [2:0] w,
                  input exp, input [8*28-1:0] name);
        begin
            ac_low2 = low; ac_re = re; ac_we = we; ac_width = w; #1;
            checks = checks + 1;
            if (ac_err !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s: low=%0d re=%b we=%b w=%03b exp=%b got=%b",
                         name, low, re, we, w, exp, ac_err);
            end
        end
    endtask

    task chk_store(input [1:0] low, input [2:0] w, input [31:0] data,
                   input [3:0] exp_we, input [31:0] exp_wdata,
                   input [8*28-1:0] name);
        begin
            al_low2 = low; al_we = 1'b1; al_width = w; al_store = data; #1;
            checks = checks + 1;
            if ((al_dmem_we !== exp_we) || (al_dmem_wdata !== exp_wdata)) begin
                errors = errors + 1;
                $display("  FAIL %0s: low=%0d w=%03b exp_we=%04b data=%08h got_we=%04b got=%08h",
                         name, low, w, exp_we, exp_wdata, al_dmem_we, al_dmem_wdata);
            end
        end
    endtask

    task chk_load(input [1:0] low, input [2:0] w, input [31:0] rdata,
                  input [31:0] exp, input [8*28-1:0] name);
        begin
            al_low2 = low; al_we = 1'b0; al_width = w; al_rdata = rdata; #1;
            checks = checks + 1;
            if (al_load !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s: low=%0d w=%03b rdata=%08h exp=%08h got=%08h",
                         name, low, w, rdata, exp, al_load);
            end
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        ac_low2 = 0; ac_re = 0; ac_we = 0; ac_width = 0;
        al_low2 = 0; al_we = 0; al_width = 0; al_store = 0; al_rdata = 0;

        $display("[1] 自然对齐检查（Load）");
        chk_addr(2'd0, 1, 0, 3'b000, 0, "lb.aligned0");
        chk_addr(2'd3, 1, 0, 3'b000, 0, "lb.aligned3");
        chk_addr(2'd0, 1, 0, 3'b001, 0, "lh.aligned0");
        chk_addr(2'd2, 1, 0, 3'b001, 0, "lh.aligned2");
        chk_addr(2'd1, 1, 0, 3'b001, 1, "lh.misaligned1");
        chk_addr(2'd3, 1, 0, 3'b001, 1, "lh.misaligned3");
        chk_addr(2'd0, 1, 0, 3'b010, 0, "lw.aligned0");
        chk_addr(2'd1, 1, 0, 3'b010, 1, "lw.misaligned1");
        chk_addr(2'd2, 1, 0, 3'b010, 1, "lw.misaligned2");
        chk_addr(2'd3, 1, 0, 3'b010, 1, "lw.misaligned3");
        chk_addr(2'd3, 1, 0, 3'b100, 0, "lbu.byte");
        chk_addr(2'd2, 1, 0, 3'b101, 0, "lhu.aligned2");
        chk_addr(2'd1, 1, 0, 3'b101, 1, "lhu.misaligned1");

        $display("[2] 自然对齐检查（Store / 无访问）");
        chk_addr(2'd1, 0, 1, 3'b001, 1, "sh.misaligned");
        chk_addr(2'd2, 0, 1, 3'b010, 1, "sw.misaligned");
        chk_addr(2'd0, 0, 1, 3'b010, 0, "sw.aligned");
        chk_addr(2'd2, 0, 0, 3'b010, 0, "no_access.no_err");
        chk_addr(2'd1, 1, 1, 3'b001, 1, "read_write.both");
        chk_addr(2'd0, 1, 0, 3'b011, 1, "reserved_width");
        chk_addr(2'd0, 0, 0, 3'b011, 0, "reserved_no_access");

        $display("[3] Store 写掩码与写数据（SB）");
        chk_store(2'd0, 3'b000, 32'h0000_00A5, 4'b0001, 32'h0000_00A5, "sb.lane0");
        chk_store(2'd1, 3'b000, 32'h0000_00A5, 4'b0010, 32'h0000_A500, "sb.lane1");
        chk_store(2'd2, 3'b000, 32'h0000_00A5, 4'b0100, 32'h00A5_0000, "sb.lane2");
        chk_store(2'd3, 3'b000, 32'h0000_00A5, 4'b1000, 32'hA500_0000, "sb.lane3");

        $display("[4] Store 写掩码与写数据（SH）");
        chk_store(2'd0, 3'b001, 32'h0000_BEEF, 4'b0011, 32'h0000_BEEF, "sh.lane0");
        chk_store(2'd2, 3'b001, 32'h0000_BEEF, 4'b1100, 32'hBEEF_0000, "sh.lane2");

        $display("[5] Store 写掩码与写数据（SW / 非 Store）");
        chk_store(2'd0, 3'b010, 32'hDEAD_BEEF, 4'b1111, 32'hDEAD_BEEF, "sw.full");
        chk_store(2'd0, 3'b010, 32'hDEAD_BEEF, 4'b1111, 32'hDEAD_BEEF, "sw.full2");
        al_we = 1'b0; al_width = 3'b010; al_store = 32'hFFFF_FFFF; #1;
        checks = checks + 1;
        if ((al_dmem_we !== 4'b0000) || (al_dmem_wdata !== 32'h0)) begin
            errors = errors + 1;
            $display("  FAIL non_store: we=%04b wdata=%08h", al_dmem_we, al_dmem_wdata);
        end

        $display("[6] Load 截取与符号扩展");
        chk_load(2'd0, 3'b000, 32'h80FF_7F01, 32'h0000_0001, "lb.lane0");
        chk_load(2'd1, 3'b000, 32'h80FF_7F01, 32'h0000_007F, "lb.lane1");
        chk_load(2'd2, 3'b000, 32'h80FF_7F01, 32'hFFFF_FFFF, "lb.lane2_sext");
        chk_load(2'd3, 3'b000, 32'h80FF_7F01, 32'hFFFF_FF80, "lb.lane3_sext");
        chk_load(2'd2, 3'b100, 32'h80FF_7F01, 32'h0000_00FF, "lbu.lane2");
        chk_load(2'd3, 3'b100, 32'h80FF_7F01, 32'h0000_0080, "lbu.lane3");
        chk_load(2'd0, 3'b001, 32'h80FF_7F01, 32'h0000_7F01, "lh.lane0");
        chk_load(2'd2, 3'b001, 32'h80FF_7F01, 32'hFFFF_80FF, "lh.lane2_sext");
        chk_load(2'd2, 3'b101, 32'h80FF_7F01, 32'h0000_80FF, "lhu.lane2");
        chk_load(2'd0, 3'b010, 32'h80FF_7F01, 32'h80FF_7F01, "lw.full");
        chk_load(2'd0, 3'b011, 32'h80FF_7F01, 32'h0000_0000, "load.reserved_width");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
