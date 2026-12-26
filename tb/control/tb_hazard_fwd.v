// tb_hazard_fwd.v - unit testbench for hazard_unit + forwarding_unit (combinational).
// Source: docs/Interface.md (v2.3) §2.2/§3.5/§3.6.
`default_nettype none
`include "riscv_defines.vh"

module tb_hazard_fwd;

    integer errors = 0;
    integer checks = 0;

    task chk(input [31:0] exp, input [31:0] got, input [8*28-1:0] name);
        begin
            checks = checks + 1;
            if (exp !== got) begin
                errors = errors + 1;
                $display("  FAIL %0s : exp=%0h got=%0h", name, exp, got);
            end
        end
    endtask

    // ==================== hazard_unit ====================
    reg        id_valid, id_uses_rs1, id_uses_rs2;
    reg [4:0]  id_rs1, id_rs2;
    reg        id_mem_write, id_mem_read, id_is_sys_inst;
    reg        ex_valid, ex_reg_write, ex_mem_write, ex_mem_read, ex_is_mul;
    reg        ex_is_sys_inst, ex_is_ecall;
    reg [4:0]  ex_rd;
    reg        mem_valid, mem_reg_write, mem_is_sys_inst;
    reg [4:0]  mem_rd;
    reg        wb_valid, wb_is_sys_inst;
    reg        ex_md_wait, ex_redirect_en, ex_stop, stop_pending;

    wire [5:0] ctrl;    // ENABLE_FORWARDING = 1
    wire [5:0] ctrl0;   // ENABLE_FORWARDING = 0

    hazard_unit #(.ENABLE_FORWARDING(1)) u_haz (
        .id_valid(id_valid), .id_rs1(id_rs1), .id_rs2(id_rs2),
        .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        .id_mem_write(id_mem_write), .id_mem_read(id_mem_read),
        .id_is_sys_inst(id_is_sys_inst),
        .ex_valid(ex_valid), .ex_rd(ex_rd), .ex_reg_write(ex_reg_write),
        .ex_mem_write(ex_mem_write), .ex_mem_read(ex_mem_read), .ex_is_mul(ex_is_mul),
        .ex_is_sys_inst(ex_is_sys_inst), .ex_is_ecall(ex_is_ecall),
        .mem_valid(mem_valid), .mem_reg_write(mem_reg_write),
        .mem_rd(mem_rd), .mem_is_sys_inst(mem_is_sys_inst),
        .wb_valid(wb_valid), .wb_is_sys_inst(wb_is_sys_inst),
        .ex_md_wait(ex_md_wait), .ex_redirect_en(ex_redirect_en),
        .ex_stop(ex_stop), .stop_pending(stop_pending),
        .stall_if(ctrl[5]), .stall_id(ctrl[4]), .stall_ex(ctrl[3]),
        .flush_id(ctrl[2]), .flush_ex(ctrl[1]), .flush_mem(ctrl[0])
    );

    hazard_unit #(.ENABLE_FORWARDING(0)) u_haz0 (
        .id_valid(id_valid), .id_rs1(id_rs1), .id_rs2(id_rs2),
        .id_uses_rs1(id_uses_rs1), .id_uses_rs2(id_uses_rs2),
        .id_mem_write(id_mem_write), .id_mem_read(id_mem_read),
        .id_is_sys_inst(id_is_sys_inst),
        .ex_valid(ex_valid), .ex_rd(ex_rd), .ex_reg_write(ex_reg_write),
        .ex_mem_write(ex_mem_write), .ex_mem_read(ex_mem_read), .ex_is_mul(ex_is_mul),
        .ex_is_sys_inst(ex_is_sys_inst), .ex_is_ecall(ex_is_ecall),
        .mem_valid(mem_valid), .mem_reg_write(mem_reg_write),
        .mem_rd(mem_rd), .mem_is_sys_inst(mem_is_sys_inst),
        .wb_valid(wb_valid), .wb_is_sys_inst(wb_is_sys_inst),
        .ex_md_wait(ex_md_wait), .ex_redirect_en(ex_redirect_en),
        .ex_stop(ex_stop), .stop_pending(stop_pending),
        .stall_if(ctrl0[5]), .stall_id(ctrl0[4]), .stall_ex(ctrl0[3]),
        .flush_id(ctrl0[2]), .flush_ex(ctrl0[1]), .flush_mem(ctrl0[0])
    );

    task haz_zero;
        begin
            id_valid = 0; id_rs1 = 0; id_rs2 = 0; id_uses_rs1 = 0; id_uses_rs2 = 0;
            id_mem_write = 0; id_mem_read = 0; id_is_sys_inst = 0;
            ex_valid = 0; ex_rd = 0; ex_reg_write = 0; ex_mem_write = 0; ex_mem_read = 0; ex_is_mul = 0;
            ex_is_sys_inst = 0; ex_is_ecall = 0;
            mem_valid = 0; mem_reg_write = 0; mem_rd = 0; mem_is_sys_inst = 0;
            wb_valid = 0; wb_is_sys_inst = 0;
            ex_md_wait = 0; ex_redirect_en = 0; ex_stop = 0; stop_pending = 0;
        end
    endtask

    // ==================== forwarding_unit ====================
    reg        f_ex_valid, f_ex_uses_rs1, f_ex_uses_rs2;
    reg [4:0]  f_ex_rs1, f_ex_rs2;
    reg        f_mem_mem_write, f_mem_valid, f_mem_reg_write, f_mem_forward_valid;
    reg [4:0]  f_mem_rs2, f_mem_rd;
    reg        f_wb_valid, f_wb_reg_write;
    reg [4:0]  f_wb_rd;
    wire [1:0] fwd_a, fwd_b, fwd_a0, fwd_b0;
    wire       fwd_mem, fwd_mem0;

    forwarding_unit #(.ENABLE_FORWARDING(1)) u_fwd (
        .ex_rs1(f_ex_rs1), .ex_rs2(f_ex_rs2), .ex_valid(f_ex_valid),
        .ex_uses_rs1(f_ex_uses_rs1), .ex_uses_rs2(f_ex_uses_rs2),
        .mem_rs2(f_mem_rs2), .mem_mem_write(f_mem_mem_write),
        .mem_valid(f_mem_valid), .mem_reg_write(f_mem_reg_write),
        .mem_forward_valid(f_mem_forward_valid), .mem_rd(f_mem_rd),
        .wb_valid(f_wb_valid), .wb_reg_write(f_wb_reg_write), .wb_rd(f_wb_rd),
        .fwd_a_sel(fwd_a), .fwd_b_sel(fwd_b), .fwd_mem_sel(fwd_mem)
    );

    forwarding_unit #(.ENABLE_FORWARDING(0)) u_fwd0 (
        .ex_rs1(f_ex_rs1), .ex_rs2(f_ex_rs2), .ex_valid(f_ex_valid),
        .ex_uses_rs1(f_ex_uses_rs1), .ex_uses_rs2(f_ex_uses_rs2),
        .mem_rs2(f_mem_rs2), .mem_mem_write(f_mem_mem_write),
        .mem_valid(f_mem_valid), .mem_reg_write(f_mem_reg_write),
        .mem_forward_valid(f_mem_forward_valid), .mem_rd(f_mem_rd),
        .wb_valid(f_wb_valid), .wb_reg_write(f_wb_reg_write), .wb_rd(f_wb_rd),
        .fwd_a_sel(fwd_a0), .fwd_b_sel(fwd_b0), .fwd_mem_sel(fwd_mem0)
    );

    task fwd_zero;
        begin
            f_ex_valid = 0; f_ex_uses_rs1 = 0; f_ex_uses_rs2 = 0;
            f_ex_rs1 = 0; f_ex_rs2 = 0;
            f_mem_mem_write = 0; f_mem_valid = 0; f_mem_reg_write = 0;
            f_mem_forward_valid = 0; f_mem_rs2 = 0; f_mem_rd = 0;
            f_wb_valid = 0; f_wb_reg_write = 0; f_wb_rd = 0;
        end
    endtask

    // ==================== 主激励 ====================
    initial begin
        // -------- hazard_unit --------
        haz_zero; #1; chk(6'b000000, ctrl, "H1 no hazard");

        haz_zero;
        id_valid = 1; id_uses_rs2 = 1; id_rs2 = 5'd5;
        ex_valid = 1; ex_is_mul = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b110010, ctrl, "MUL use rs2");
        id_mem_write = 1;
        #1; chk(6'b000000, ctrl, "MUL to store data");
            chk(6'b110010, ctrl0, "MUL store no forwarding");
        id_uses_rs1 = 1; id_rs1 = 5'd5;
        #1; chk(6'b110010, ctrl, "MUL to store address");

        haz_zero;
        id_valid = 1; id_uses_rs1 = 1; id_rs1 = 5'd5;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b110010, ctrl, "H2 load-use rs1");

        haz_zero;
        id_valid = 1; id_uses_rs2 = 1; id_rs2 = 5'd5;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b110010, ctrl, "H3 load-use rs2");

        haz_zero;
        id_valid = 1; id_uses_rs2 = 1; id_rs2 = 5'd5; id_mem_write = 1;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b000000, ctrl, "H4 store rs2 no stall");

        haz_zero;
        id_valid = 1; id_uses_rs1 = 1; id_rs1 = 5'd5; id_mem_write = 1;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b110010, ctrl, "H5 store addr stalls");

        haz_zero;
        id_valid = 1; id_uses_rs1 = 1; id_rs1 = 5'd0;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd0;
        #1; chk(6'b000000, ctrl, "H6 load rd=x0");

        haz_zero;
        id_valid = 1; id_uses_rs1 = 1; id_rs1 = 5'd3;
        ex_valid = 1; ex_mem_read = 0; ex_reg_write = 1; ex_rd = 5'd3;
        #1; chk(6'b000000, ctrl, "H7 EX ALU fwd no stall");

        haz_zero;
        id_valid = 1; id_mem_read = 1;
        ex_valid = 1; ex_mem_write = 1;
        #1; chk(6'b110010, ctrl, "H8 structural");

        haz_zero; ex_md_wait = 1;
        #1; chk(6'b111001, ctrl, "H9 md_wait");

        haz_zero; ex_redirect_en = 1;
        #1; chk(6'b000110, ctrl, "H10 redirect");

        haz_zero; ex_redirect_en = 1; ex_valid = 1; ex_is_ecall = 1;
        #1; chk(6'b000111, ctrl, "H11 redirect ecall");

        haz_zero; ex_stop = 1;
        #1; chk(6'b100110, ctrl, "H12 ex_stop");

        haz_zero; stop_pending = 1;
        #1; chk(6'b100111, ctrl, "H13 stop_pending");

        haz_zero; id_valid = 1; id_is_sys_inst = 1; ex_valid = 1;
        #1; chk(6'b110010, ctrl, "H14 sys wait drain");

        haz_zero; ex_valid = 1; ex_is_sys_inst = 1;
        #1; chk(6'b110010, ctrl, "H15 sys in EX blocks");

        haz_zero; ex_stop = 1; ex_redirect_en = 1;
        #1; chk(6'b100110, ctrl, "H16 stop beats redirect");

        haz_zero; stop_pending = 1; ex_stop = 1;
        #1; chk(6'b100111, ctrl, "H17 pending beats stop");

        haz_zero;
        id_valid = 1; id_uses_rs1 = 1; id_rs1 = 5'd5;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        ex_md_wait = 1;
        #1; chk(6'b111001, ctrl, "H18 md_wait beats hazard");

        // H19：ENABLE_FORWARDING=0 时 Store rs2 例外失效（同一个输入）
        haz_zero;
        id_valid = 1; id_uses_rs2 = 1; id_rs2 = 5'd5; id_mem_write = 1;
        ex_valid = 1; ex_mem_read = 1; ex_reg_write = 1; ex_rd = 5'd5;
        #1; chk(6'b110010, ctrl0, "H19 no-fwd store rs2 stalls");

        // -------- forwarding_unit：13 组 --------
        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_ex_uses_rs2 = 1; f_ex_rs2 = 5'd4;
        #1; chk(2'b00, fwd_a, "F1 a");
            chk(2'b00, fwd_b, "F1 b");
            chk(1'b0,  fwd_mem, "F1 mem");

        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd3;
        f_mem_forward_valid = 1;
        #1; chk(2'b01, fwd_a, "F2 a");
            chk(2'b00, fwd_b, "F2 b");
            chk(1'b0,  fwd_mem, "F2 mem");

        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd3;
        #1; chk(2'b10, fwd_a, "F3 a");
            chk(2'b00, fwd_b, "F3 b");
            chk(1'b0,  fwd_mem, "F3 mem");

        // F4：MEM 命中但数据未就绪（Load），绝不能回退到 WB
        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd3;
        f_mem_forward_valid = 0;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd3;
        #1; chk(2'b00, fwd_a, "F4 a no fallback");
            chk(2'b00, fwd_b, "F4 b");
            chk(1'b0,  fwd_mem, "F4 mem");

        // F5：就绪时取 EX/MEM（优先于 WB）
        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd3;
        f_mem_forward_valid = 1;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd3;
        #1; chk(2'b01, fwd_a, "F5 a priority");
            chk(2'b00, fwd_b, "F5 b");
            chk(1'b0,  fwd_mem, "F5 mem");

        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd0;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd0;
        f_mem_forward_valid = 1;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd0;
        #1; chk(2'b00, fwd_a, "F6 a rd=0");
            chk(2'b00, fwd_b, "F6 b");
            chk(1'b0,  fwd_mem, "F6 mem");

        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs1 = 0; f_ex_rs1 = 5'd3;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd3;
        f_mem_forward_valid = 1;
        #1; chk(2'b00, fwd_a, "F7 a uses_rs1=0");
            chk(2'b00, fwd_b, "F7 b");
            chk(1'b0,  fwd_mem, "F7 mem");

        fwd_zero;
        f_ex_valid = 0; f_ex_uses_rs1 = 1; f_ex_rs1 = 5'd3;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd3;
        f_mem_forward_valid = 1;
        #1; chk(2'b00, fwd_a, "F8 a ex_valid=0");
            chk(2'b00, fwd_b, "F8 b");
            chk(1'b0,  fwd_mem, "F8 mem");

        fwd_zero;
        f_ex_valid = 1; f_ex_uses_rs2 = 1; f_ex_rs2 = 5'd4;
        f_mem_valid = 1; f_mem_reg_write = 1; f_mem_rd = 5'd4;
        f_mem_forward_valid = 1;
        #1; chk(2'b00, fwd_a, "F9 a");
            chk(2'b01, fwd_b, "F9 b rs2");
            chk(1'b0,  fwd_mem, "F9 mem");

        // F10：Store 写数据 WB->MEM 前递
        fwd_zero;
        f_mem_valid = 1; f_mem_mem_write = 1; f_mem_rs2 = 5'd5;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd5;
        #1; chk(2'b00, fwd_a, "F10 a");
            chk(2'b00, fwd_b, "F10 b");
            chk(1'b1,  fwd_mem, "F10 mem store fwd");

        // F11：rs2 不匹配
        fwd_zero;
        f_mem_valid = 1; f_mem_mem_write = 1; f_mem_rs2 = 5'd5;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd6;
        #1; chk(2'b00, fwd_a, "F11 a");
            chk(2'b00, fwd_b, "F11 b");
            chk(1'b0,  fwd_mem, "F11 mem mismatch");

        // F12：WB 不是写者
        fwd_zero;
        f_mem_valid = 1; f_mem_mem_write = 1; f_mem_rs2 = 5'd5;
        f_wb_valid = 1; f_wb_reg_write = 0; f_wb_rd = 5'd5;
        #1; chk(2'b00, fwd_a, "F12 a");
            chk(2'b00, fwd_b, "F12 b");
            chk(1'b0,  fwd_mem, "F12 mem not writer");

        // F13：ENABLE_FORWARDING=0 时三个输出全 0
        fwd_zero;
        f_mem_valid = 1; f_mem_mem_write = 1; f_mem_rs2 = 5'd5;
        f_wb_valid = 1; f_wb_reg_write = 1; f_wb_rd = 5'd5;
        #1; chk(2'b00, fwd_a0, "F13 a disabled");
            chk(2'b00, fwd_b0, "F13 b disabled");
            chk(1'b0,  fwd_mem0, "F13 mem disabled");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire