// tb_mul_div.v - unit testbench for rtl/ex_stage/mul_div.v (RV32M).
// Source: docs/Interface.md (v2.3) §4.3. Owner: B.
// 覆盖：流水乘法、Radix-4 除法的逐拍握手、8 条乘除指令、符号/除零/溢出边界、随机对拍与复位取消。
`default_nettype none
`include "riscv_defines.vh"

module tb_mul_div;

    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         start = 1'b0;
    reg  [2:0]  md_op;
    reg  [31:0] src_a, src_b;
    wire        mul_valid;
    wire [31:0] mul_result;
    wire        busy;
    wire        done;
    wire [31:0] result;

    integer errors = 0;
    integer checks = 0;
    integer seed   = 32'h1234_5678;
    integer i;

    always #5 clk = ~clk;   // 100 MHz

    mul_div dut (
        .clk(clk),
        .rst_n(rst_n),
        .start(start),
        .md_op(md_op),
        .src_a(src_a),
        .src_b(src_b),
        .mul_valid(mul_valid), .mul_result(mul_result),
        .div_busy(busy), .div_done(done), .div_result(result)
    );

    // 参考模型：按 RISC-V 规范计算期望值。
    function [31:0] ref_model;
        input [2:0]  op;
        input [31:0] a;
        input [31:0] b;
        reg signed [63:0] p;
        begin
            case (op)
                `MD_MUL: begin
                    p = $signed(a) * $signed(b);
                    ref_model = p[31:0];
                end
                `MD_MULH: begin
                    p = $signed(a) * $signed(b);
                    ref_model = p[63:32];
                end
                `MD_MULHSU: begin
                    p = $signed(a) * $signed({1'b0, b});
                    ref_model = p[63:32];
                end
                `MD_MULHU: begin
                    p = {32'b0, a} * {32'b0, b};
                    ref_model = p[63:32];
                end
                `MD_DIV: begin
                    if (b == 32'd0)
                        ref_model = 32'hFFFF_FFFF;
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        ref_model = 32'h8000_0000;
                    else
                        ref_model = $signed(a) / $signed(b);
                end
                `MD_DIVU: begin
                    if (b == 32'd0)
                        ref_model = 32'hFFFF_FFFF;
                    else
                        ref_model = a / b;
                end
                `MD_REM: begin
                    if (b == 32'd0)
                        ref_model = a;
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        ref_model = 32'd0;
                    else
                        ref_model = $signed(a) % $signed(b);
                end
                `MD_REMU: begin
                    if (b == 32'd0)
                        ref_model = a;
                    else
                        ref_model = a % b;
                end
                default: ref_model = 32'd0;
            endcase
        end
    endfunction

    // 从接受请求的边沿算起，每个有效字节需要四次两位迭代。
    // 有符号指令按幅值计时。幅值相等且大于 1 时仍须迭代。
    function integer div_cycles;
        input [2:0] op;
        input [31:0] a, b;
        reg [31:0] n, d;
        begin
            n = (!op[0] && a[31]) ? -a : a;
            d = (!op[0] && b[31]) ? -b : b;
            if (!op[2] || d <= 1 || n < d) div_cycles = 0;
            else if (n <= 32'hff)          div_cycles = 4;
            else if (n <= 32'hffff)        div_cycles = 8;
            else if (n <= 32'hff_ffff)     div_cycles = 12;
            else                           div_cycles = 16;
        end
    endfunction

    task check_state;
        input [2:0] expected;
        input integer elapsed;
        input [8*28-1:0] name;
        begin
            checks = checks + 1;
            if ({mul_valid, busy, done} !== expected) begin
                errors = errors + 1;
                $display("  FAIL %0s edge+%0d: {mul_valid,busy,done} exp=%b got=%b",
                         name, elapsed, expected, {mul_valid, busy, done});
            end
        end
    endtask

    task run_md(input [2:0] op, input [31:0] a, input [31:0] b,
                input [8*28-1:0] name);
        reg [31:0] exp, got;
        integer elapsed, latency;
        begin
            exp = ref_model(op, a, b);
            latency = div_cycles(op, a, b);
            @(negedge clk);
            start = 1'b1; md_op = op; src_a = a; src_b = b;
            @(posedge clk); #1;
            start = 1'b0;

            // 固定次数采样，同时捕获提前完成、busy 中断和超期。
            for (elapsed = 0; elapsed < latency; elapsed = elapsed + 1) begin
                check_state(3'b010, elapsed, name);
                @(posedge clk); #1;
            end
            check_state(op[2] ? 3'b001 : 3'b100, latency, name);
            got = op[2] ? result : mul_result;
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("  FAIL %0s: op=%0d a=%08h b=%08h exp=%08h got=%08h",
                         name, op, a, b, exp, got);
            end

            // 没有下一次请求时，两条通路均须回到空闲。
            @(posedge clk); #1;
            check_state(3'b000, latency + 1, name);
        end
    endtask

    task run_div_set;
        input [31:0] a, b;
        input [8*28-1:0] name;
        begin
            run_md(`MD_DIV,  a, b, name);
            run_md(`MD_REM,  a, b, name);
            run_md(`MD_DIVU, a, b, name);
            run_md(`MD_REMU, a, b, name);
        end
    endtask

    initial begin
        #3_000_000;
        $display("TB TIMEOUT");
        $finish;
    end

    initial begin
        // 复位释放
        repeat (3) @(posedge clk);
        @(negedge clk); rst_n = 1'b1;
        #1;
        check_state(3'b000, 0, "reset.idle");

        $display("[1] MUL（低 32 位）");
        run_md(`MD_MUL, 32'd3, 32'd5, "mul.small");
        run_md(`MD_MUL, 32'hFFFF_FFFD, 32'd5, "mul.neg");
        run_md(`MD_MUL, 32'h0001_0000, 32'h0001_0000, "mul.low_truncate");
        run_md(`MD_MUL, 32'hFFFF_FFFF, 32'hFFFF_FFFF, "mul.wrap_one");

        $display("[2] MULH（有符号高 32 位）");
        run_md(`MD_MULH, 32'h7FFF_FFFF, 32'h7FFF_FFFF, "mulh.max_pos");
        run_md(`MD_MULH, 32'h8000_0000, 32'h8000_0000, "mulh.min_neg");
        run_md(`MD_MULH, 32'hFFFF_FFFF, 32'hFFFF_FFFF, "mulh.neg_one");
        run_md(`MD_MULH, 32'hFFFF_FFFD, 32'd5, "mulh.neg_small");

        $display("[3] MULHSU / MULHU");
        run_md(`MD_MULHSU, 32'hFFFF_FFFF, 32'hFFFF_FFFF, "mulhsu.neg_one_x_maxu");
        run_md(`MD_MULHSU, 32'h8000_0000, 32'hFFFF_FFFF, "mulhsu.min_neg_x_maxu");
        run_md(`MD_MULHU,  32'hFFFF_FFFF, 32'hFFFF_FFFF, "mulhu.max_sq");
        run_md(`MD_MULHU,  32'h8000_0000, 32'd2, "mulhu.carry_out");

        $display("[4] DIV（有符号，向零截断）");
        run_md(`MD_DIV, 32'd7, 32'd2, "div.pos");
        run_md(`MD_DIV, 32'hFFFF_FFF9, 32'd2, "div.neg_pos");
        run_md(`MD_DIV, 32'd7, 32'hFFFF_FFFE, "div.pos_neg");
        run_md(`MD_DIV, 32'hFFFF_FFF9, 32'hFFFF_FFFE, "div.neg_neg");
        run_md(`MD_DIV, 32'hFFFF_FFFF, 32'd2, "div.neg_one_by_two");
        run_md(`MD_DIV, 32'd0, 32'd5, "div.zero");
        run_md(`MD_DIV, 32'd1, 32'd0, "div.by_zero");
        run_md(`MD_DIV, 32'h8000_0000, 32'hFFFF_FFFF, "div.overflow");

        $display("[5] REM（余数符号随被除数）");
        run_md(`MD_REM, 32'd7, 32'd2, "rem.pos");
        run_md(`MD_REM, 32'hFFFF_FFF9, 32'd2, "rem.neg_pos");
        run_md(`MD_REM, 32'd7, 32'hFFFF_FFFE, "rem.pos_neg");
        run_md(`MD_REM, 32'hFFFF_FFF9, 32'hFFFF_FFFE, "rem.neg_neg");
        run_md(`MD_REM, 32'd5, 32'd0, "rem.by_zero");
        run_md(`MD_REM, 32'h8000_0000, 32'hFFFF_FFFF, "rem.overflow");

        $display("[6] DIVU / REMU（无符号）");
        run_md(`MD_DIVU, 32'hFFFF_FFFF, 32'd2, "divu.max");
        run_md(`MD_DIVU, 32'd7, 32'd2, "divu.small");
        run_md(`MD_DIVU, 32'd5, 32'd0, "divu.by_zero");
        run_md(`MD_REMU, 32'hFFFF_FFFF, 32'd2, "remu.max");
        run_md(`MD_REMU, 32'd7, 32'd2, "remu.small");
        run_md(`MD_REMU, 32'd5, 32'd0, "remu.by_zero");

        $display("[7] 快速返回、按字节跳过前导零、Radix-4 商位选择");
        run_div_set(0, 0, "zero.by.zero");
        run_div_set(-7, 0, "neg.by.zero");
        run_div_set(32'h8000_0000, 1, "min.by.one");
        run_div_set(-7, -1, "neg.by.neg_one");
        run_div_set(-7, 8, "less.signed");
        run_div_set(32'h7fff_ffff, 32'h8000_0000, "less.unsigned");
        run_div_set(-7, 7, "equal.magnitudes");
        run_div_set(32'h8000_0000, 32'h8000_0000, "min.by.min");
        for (i = 8; i <= 24; i = i + 8) begin
            run_div_set((32'd1 << i) - 1, 3, "below.byte.boundary");
            run_div_set(32'd1 << i, 3, "at.byte.boundary");
            run_div_set(1 - (32'd1 << i), -3, "neg.below.boundary");
            run_div_set(-(32'd1 << i), -3, "neg.at.boundary");
        end
        // 3D 依次为 0xffffffff、0x1_00000002、0x2_00000001，截位会错选商 3。
        run_div_set(32'hffff_ffff, 32'h5555_5555, "three.d.exact");
        run_div_set(32'hffff_ffff, 32'h5555_5556, "three.d.bit32");
        run_div_set(32'hffff_ffff, 32'haaaa_aaab, "three.d.bit33");
        run_div_set(32'hffff_ffff, 32'hffff_ffff, "max.by.max");

        $display("[8] 随机对拍（每指令 40 组）");
        for (i = 0; i < 40; i = i + 1) begin
            src_a = $random(seed); src_b = $random(seed);
            run_md(`MD_MUL,    src_a, src_b, "rand.mul");
            run_md(`MD_MULH,   src_a, src_b, "rand.mulh");
            run_md(`MD_MULHSU, src_a, src_b, "rand.mulhsu");
            run_md(`MD_MULHU,  src_a, src_b, "rand.mulhu");
            run_md(`MD_DIV,    src_a, src_b, "rand.div");
            run_md(`MD_DIVU,   src_a, src_b, "rand.divu");
            run_md(`MD_REM,    src_a, src_b, "rand.rem");
            run_md(`MD_REMU,   src_a, src_b, "rand.remu");
        end

        $display("[9] 连续发射四种乘法，结果按拍刷新");
        for (i = 0; i < 64; i = i + 1) begin
            @(negedge clk);
            start = 1; md_op = {1'b0, i[1:0]};
            src_a = $random(seed); src_b = $random(seed);
            @(posedge clk); #1;
            checks = checks + 1;
            if ({mul_valid, busy, done} !== 3'b100 ||
                mul_result !== ref_model(md_op, src_a, src_b)) begin
                errors = errors + 1;
                $display("  FAIL streamed multiply %0d", i);
            end
        end
        @(negedge clk); start = 0; rst_n = 0;
        @(posedge clk); #1;
        check_state(3'b000, 0, "reset.multiply");
        @(negedge clk); rst_n = 1;

        $display("[10] busy 期间忽略新请求，包括最后一次迭代");
        @(negedge clk);
        start = 1; md_op = `MD_DIVU; src_a = 32'hffff_ffff; src_b = 7;
        @(posedge clk); #1;
        for (i = 0; i < 16; i = i + 1) begin
            check_state(3'b010, i, "busy.ignore");
            @(negedge clk);
            start = (i == 2 || i == 5 || i == 15);
            md_op = (i == 2) ? `MD_REMU : `MD_MUL;
            src_a = 3; src_b = (i == 2) ? 0 : 4;
            @(posedge clk); #1;
        end
        start = 0;
        check_state(3'b001, 16, "busy.ignore");
        checks = checks + 1;
        if (result !== 32'h2492_4924) begin
            errors = errors + 1;
            $display("  FAIL busy.ignore: exp=24924924 got=%08h", result);
        end
        @(posedge clk); #1;
        check_state(3'b000, 17, "busy.ignore");

        $display("[11] 运算中复位取消");
        @(negedge clk);
        start = 1; md_op = `MD_REM; src_a = 32'h8000_0000; src_b = 7;
        @(posedge clk); #1;
        start = 0;
        repeat (3) @(posedge clk);
        #1;
        check_state(3'b010, 3, "reset.before");
        @(negedge clk); rst_n = 0;
        @(posedge clk); #1;
        check_state(3'b000, 0, "reset.cancel");
        @(negedge clk); rst_n = 1;
        run_md(`MD_MUL, 32'd6, 32'd7, "reset.recover.mul");
        run_md(`MD_DIV, -12345, 7, "reset.recover.div");

        if (errors == 0) $display("TB PASS (%0d checks)", checks);
        else             $display("TB FAIL (%0d errors / %0d checks)", errors, checks);
        $finish;
    end

endmodule

`default_nettype wire
