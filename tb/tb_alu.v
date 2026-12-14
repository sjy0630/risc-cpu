// tb_alu.v - unit testbench for rtl/backend/alu.v (RV32I ALU).
// Source: docs/Interface.md (v2.3) §4.1. Owner: B.
`default_nettype none
`include "riscv_defines.vh"

module tb_alu;

    reg  [31:0] src_a;
    reg  [31:0] src_b;
    reg  [3:0]  alu_op;
    wire [31:0] alu_result;

    integer errors = 0;
    integer checks = 0;

    alu dut (
        .src_a(src_a),
        .src_b(src_b),
        .alu_op(alu_op),
        .alu_result(alu_result)
    );

    task chk(input [3:0] op, input [31:0] a, input [31:0] b,
             input [31:0] exp, input [8*24-1:0] name);
        begin
            alu_op = op; src_a = a; src_b = b; #1;
            checks = checks + 1;
            if (alu_result !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s: a=%08h b=%08h exp=%08h got=%08h",
                         name, a, b, exp, alu_result);
            end
        end
    endtask

    initial begin
        #100000;
        $display("TB TIMEOUT");
        $fatal;
    end

    initial begin
        alu_op = `ALU_ADD; src_a = 0; src_b = 0;

        $display("[1] ADD / SUB");
        chk(`ALU_ADD,  32'h0000_0001, 32'h0000_0002, 32'h0000_0003, "add.small");
        chk(`ALU_ADD,  32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0000, "add.wrap");
        chk(`ALU_ADD,  32'h7FFF_FFFF, 32'h0000_0001, 32'h8000_0000, "add.overflow_wrap");
        chk(`ALU_SUB,  32'h0000_0005, 32'h0000_0003, 32'h0000_0002, "sub.small");
        chk(`ALU_SUB,  32'h0000_0000, 32'h0000_0001, 32'hFFFF_FFFF, "sub.borrow");
        chk(`ALU_SUB,  32'h8000_0000, 32'h0000_0001, 32'h7FFF_FFFF, "sub.wrap");

        $display("[2] SLL / SRL / SRA");
        chk(`ALU_SLL,  32'h0000_0001, 32'h0000_0000, 32'h0000_0001, "sll.0");
        chk(`ALU_SLL,  32'h0000_0001, 32'h0000_001F, 32'h8000_0000, "sll.31");
        chk(`ALU_SLL,  32'hFFFF_FFFF, 32'h0000_0004, 32'hFFFF_FFF0, "sll.low_bits");
        chk(`ALU_SLL,  32'h0000_0001, 32'h0000_0020, 32'h0000_0001, "sll.shamt_5bit");
        chk(`ALU_SRL,  32'h8000_0000, 32'h0000_0004, 32'h0800_0000, "srl.logical");
        chk(`ALU_SRL,  32'h8000_0000, 32'h0000_001F, 32'h0000_0001, "srl.31");
        chk(`ALU_SRL,  32'hFFFF_FFFF, 32'h0000_0020, 32'hFFFF_FFFF, "srl.shamt_5bit");
        chk(`ALU_SRA,  32'h8000_0000, 32'h0000_0004, 32'hF800_0000, "sra.negative");
        chk(`ALU_SRA,  32'h8000_0000, 32'h0000_001F, 32'hFFFF_FFFF, "sra.31");
        chk(`ALU_SRA,  32'h7FFF_FFFF, 32'h0000_0004, 32'h07FF_FFFF, "sra.positive");

        $display("[3] SLT / SLTU");
        chk(`ALU_SLT,  32'hFFFF_FFFF, 32'h0000_0000, 32'h0000_0001, "slt.neg_lt_zero");
        chk(`ALU_SLT,  32'h8000_0000, 32'h7FFF_FFFF, 32'h0000_0001, "slt.min_lt_max");
        chk(`ALU_SLT,  32'h0000_0005, 32'h0000_0005, 32'h0000_0000, "slt.equal");
        chk(`ALU_SLT,  32'h7FFF_FFFF, 32'hFFFF_FFFF, 32'h0000_0000, "slt.max_ge_neg");
        chk(`ALU_SLTU, 32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0000, "sltu.max_ge_one");
        chk(`ALU_SLTU, 32'h0000_0001, 32'hFFFF_FFFF, 32'h0000_0001, "sltu.one_lt_max");
        chk(`ALU_SLTU, 32'h8000_0000, 32'h7FFF_FFFF, 32'h0000_0000, "sltu.msb_set");

        $display("[4] XOR / OR / AND");
        chk(`ALU_XOR,  32'hF0F0_F0F0, 32'h0F0F_0F0F, 32'hFFFF_FFFF, "xor.complement");
        chk(`ALU_XOR,  32'hAAAA_5555, 32'hFFFF_FFFF, 32'h5555_AAAA, "xor.invert");
        chk(`ALU_OR,   32'hF000_0000, 32'h0000_00FF, 32'hF000_00FF, "or.merge");
        chk(`ALU_AND,  32'hFFFF_00FF, 32'h0F0F_0F0F, 32'h0F0F_000F, "and.mask");

        $display("[5] COPYB / illegal op");
        chk(`ALU_COPYB, 32'hDEAD_BEEF, 32'h1234_5000, 32'h1234_5000, "copyb.lui_imm");
        chk(`ALU_COPYB, 32'h0000_0000, 32'hFFFF_FFFF, 32'hFFFF_FFFF, "copyb.all_ones");
        chk(4'd15,     32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'h0000_0000, "illegal.default_zero");
        chk(4'd11,     32'h1234_5678, 32'h8765_4321, 32'h0000_0000, "illegal.reserved_zero");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
