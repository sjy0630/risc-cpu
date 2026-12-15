// tb_if.v - 把真实的同步 BRAM 接到取指单元，检查 PC、指令与预测是否对齐。
`default_nettype none
`include "mem_init_path.vh"

module tb_if;
    reg clk = 0, rst_n = 0;
    reg stall = 1, stop = 0, redirect = 0;
    reg update = 0, taken = 0;
    reg [31:0] target = 0, train_pc = 0;
    wire [31:0] pc, pc_next, pc_plus4, pred, inst;
    wire en, valid;
    integer errors = 0;

    pc_bpu #(.BPU_MODE(2)) u_if (
        .clk(clk), .rst_n(rst_n), .stall_if(stall), .stop_fetch(stop),
        .ex_redirect_en(redirect), .ex_redirect_pc(target),
        .ex_bpu_update_en(update), .ex_pc(train_pc),
        .ex_actual_taken(taken), .ex_actual_target(32'd12),
        .pc(pc), .pc_plus4(pc_plus4), .pc_next(pc_next),
        .imem_en(en), .if_valid(valid), .if_pred_next_pc(pred)
    );

    bram_sp #(.ADDR_W(8), .INIT_FILE(`INIT_TEST_HEX)) u_imem (
        .clk(clk), .en(en), .we(4'b0), .addr(pc_next), .wdata(32'd0), .rdata(inst)
    );

    task tick;
        begin
            #5 clk = 1;
            #5 clk = 0;
        end
    endtask

    task check;
        input ok;
        input [8*40-1:0] label;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL %0s pc=%h inst=%h prediction=%h", label, pc, inst, pred);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        tick;
        check(!valid && !en, "reset");
        rst_n = 1;
        tick;
        check(valid && pc == 0 && inst == 32'h11223344, "first read despite stall");
        tick;
        check(!en && pc == 0 && inst == 32'h11223344, "stall holds ROM and PC");

        redirect = 1;
        target = 4;
        tick;
        check(pc == 4 && inst == 32'hdeadbeef, "redirect overrides stall");
        stop = 1;
        target = 0;
        tick;
        check(!en && pc == 4 && inst == 32'hdeadbeef, "stop overrides redirect");
        stop = 0;
        tick;
        redirect = 0;
        check(pc == 0 && pred == 4, "cold BTB");

        // 固定查询 PC=0。饱和到 11 后，一次不跳仍预测跳，第二次才翻转。
        update = 1;
        taken = 1;
        tick; tick; tick;
        taken = 0;
        tick;
        check(pred == 12, "saturate taken");
        tick;
        check(pred == 4, "weak not taken");
        tick; tick;
        taken = 1;
        tick;
        check(pred == 4, "saturate not taken");
        tick;
        check(pred == 12, "weak taken");

        train_pc = 256; // 与 0 的 PC[7:2] 相同，但 tag 不同
        tick;
        check(pred == 4, "BTB tag replacement");
        update = 0;
        stall = 0;
        tick;
        check(pc == 4 && inst == 32'hdeadbeef, "resume");
        if (errors == 0) $display("TB PASS (IF)");
        else $display("TB FAIL (%0d errors)", errors);
        $finish;
    end
endmodule

`default_nettype wire
