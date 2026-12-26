// tb_mul_pipeline.v - 用退休顺序、写回数据及相邻退休间隔检查乘法流水线。
`default_nettype none
`include "riscv_defines.vh"

module tb_mul_pipeline;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    wire [31:0] ia, da, store_addr, wd, halt_pc, pc, wb_data;
    wire [4:0] wb_rd;
    wire [3:0] mask;
    wire [2:0] reason;
    wire ie, de, re, halt, retire, we, trap;
    reg [31:0] rom [0:255];
    reg [31:0] ram [0:1];
    reg [31:0] inst, data;

    cpu_top #(
        .ENABLE_FORWARDING(1), .BPU_MODE(2), .ENABLE_M(1), .ENABLE_CSR(1)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(ia), .imem_en(ie), .imem_rdata(inst),
        .dmem_addr(da), .dmem_st_addr(store_addr), .dmem_en(de), .dmem_re(re),
        .dmem_we(mask), .dmem_wdata(wd), .dmem_rdata(data),
        .halt(halt), .halt_reason(reason), .halt_pc(halt_pc),
        .debug_wb_valid(retire), .debug_wb_pc(pc), .debug_wb_rf_we(we),
        .debug_wb_rf_wnum(wb_rd), .debug_wb_rf_wdata(wb_data),
        .debug_trap_valid(trap), .debug_trap_pc(), .debug_trap_cause()
    );

    // rd=0 表示不写寄存器。gap=0 表示首条或重定向后只核对顺序和结果。
    integer words = 0, count = 0;
    reg [31:0] want_pc [0:255], want_data [0:255];
    reg [4:0] want_rd [0:255];
    integer want_gap [0:255];
    task emit;
        input [31:0] ins;
        input [4:0] rd;
        input [31:0] value;
        input integer gap;
        begin
            rom[words] = ins;
            want_pc[count] = words * 4;
            want_rd[count] = rd;
            want_data[count] = value;
            want_gap[count] = gap;
            words = words + 1;
            count = count + 1;
        end
    endtask

    task md;
        input [2:0] op;
        input [4:0] rd, rs1, rs2;
        input [31:0] value;
        input integer gap;
        begin
            emit({7'b0000001,rs2,rs1,op,rd,7'b0110011}, rd, value, gap);
        end
    endtask

    integer i;
    initial begin
        for (i=0; i<256; i=i+1) rom[i] = `INST_NOP;
        emit(32'hfff00093, 1, -1, 0); // addi x1,x0,-1
        emit(32'hffe00113, 2, -2, 1);
        emit(32'h00200193, 3,  2, 1);
        emit(32'h00300213, 4,  3, 1);

        // 交替变换操作数与目的寄存器，100 条 MUL 必须逐拍退休。
        for (i=0; i<100; i=i+1)
            md(`MD_MUL, 5'd8 + {1'b0,i[3:0]}, i[0] ? 2 : 3, 4, i[0] ? -6 : 6, 1);
        // 依赖链的首条紧随独立流，之后每次都需从 WB 前递上一个乘积。
        md(`MD_MUL, 26, 3, 4, 6, 1);
        for (i=1; i<100; i=i+1)
            md(`MD_MUL, 26, 26, 1, i[0] ? -6 : 6, 2);

        md(`MD_MULH,   8, 2, 1,  0, 1);
        md(`MD_MULHSU, 8, 2, 1, -2, 1);
        md(`MD_MULHU,  8, 2, 1, -3, 1);
        md(`MD_MUL,    8, 3, 4,  6, 1);
        emit(32'h004404b3, 9, 9, 2);   // add x9,x8,x4，取最近一次写 x8 的结果
        md(`MD_MUL, 10, 9, 2, -18, 1); // ALU -> MUL
        md(`MD_MUL, 11, 1, 10, 18, 2); // MUL -> MUL

        emit(32'h00b02023, 0,  0, 1); // sw x11,0(x0)，数据前递，无需停顿
        emit(32'h00002603, 12, 18, 2); // lw x12,0(x0)，单端口冲突
        md(`MD_MUL, 13, 12, 3, 36, 2); // Load -> MUL
        md(`MD_MUL, 14,  3, 3,  4, 1);
        emit(32'h00d72023, 0,  0, 2); // sw x13,0(x14)，地址必须等一拍
        emit(32'h00402783, 15, 36, 2); // lw x15,4(x0)

        // 独立 DIV 启动会清空下一拍 EX/MEM，仍须保留本拍较老的乘积。
        md(`MD_MUL, 24,  1,  4, -3, 1);
        md(`MD_DIV, 25,  2,  3, -1, 6); // 启动、4 拍迭代、交付
        md(`MD_MUL, 16,  4,  4,  9, 1);
        md(`MD_DIV, 17, 16,  3,  4, 7); // 另等 1 拍乘积
        md(`MD_MUL, 18, 17,  4, 12, 1);
        md(`MD_REM, 19, 18, 16,  3, 7);
        // 连续快速返回和依赖前递。x28 为除零余数，x29 为 -2 / -1。
        md(`MD_DIVU, 27,  3,  4,  0, 2);
        md(`MD_REM,  28,  2, 27, -2, 2);
        md(`MD_DIV,  29, 28,  1,  2, 2);
        md(`MD_MUL,  30, 29,  4,  6, 1);
        // 补齐 2、3、4 个有效字节的整核退休间隔，含背靠背除法。
        emit(32'h000012b7, 5,  4096, 1); // lui x5,1
        emit(32'h00010337, 6, 65536, 1); // lui x6,16
        md(`MD_DIVU, 5, 5, 3,         2048, 10);
        md(`MD_REMU, 6, 6, 4,            1, 14);
        md(`MD_DIVU, 7, 1, 3, 32'h7fff_ffff, 18);
        md(`MD_MUL, 20, 19,  3,  6, 1);
        emit(32'h008a0463, 0, 0, 2);   // beq x20,x8,+8
        rom[words] = 32'h02420433;     // 错误路径的 mul x8,x4,x4 不得写回
        words = words + 1;
        md(`MD_MUL, 21,  8, 4,  18, 0);
        md(`MD_MUL,  0,  8, 8,   0, 1);
        md(`MD_MUL, 22,  0, 4,   0, 1); // x0 无假依赖
        md(`MD_MUL, 23, 21, 2, -36, 1); // 必须在停机前完成
        rom[words] = 32'h00100073;
        rom[words+1] = 32'h02420433;
        repeat (3) @(negedge clk);
        rst_n = 1;
    end

    integer cycles = 0, last = 0, n = 0, stores = 0, loads = 0;
    task check;
        input ok;
        input [8*32-1:0] label;
        begin
            if (ok !== 1'b1) begin
                $display("TB FAIL %0s cycle=%0d pc=%h n=%0d rd=%0d data=%h gap=%0d",
                         label, cycles, pc, n, wb_rd, wb_data, cycles-last);
                $finish;
            end
        end
    endtask

    always @(posedge clk) begin
        if (ie) inst <= rom[ia[9:2]];
        if (rst_n) begin
            cycles = cycles + 1;
            check(cycles < 600, "timeout");
            check(!trap && (!we || retire), "unexpected trap or write");
            if (de && re) begin
                check(da == loads*4 && mask == 0, "load address");
                data <= ram[da[2]];
                loads = loads + 1;
            end
            if (de && |mask) begin
                check(da == stores*4 && da == store_addr && mask == 4'hf, "store address");
                check(wd == (stores == 0 ? 18 : 36), "store data");
                ram[da[2]] <= wd;
                stores = stores + 1;
            end
            if (retire) begin
                check(n < count && pc == want_pc[n], "retire order");
                check(we == (want_rd[n] != 0), "write enable");
                if (we) check(wb_rd == want_rd[n] && wb_data == want_data[n], "writeback");
                check(want_gap[n] == 0 || cycles-last == want_gap[n], "retire interval");
                last = cycles;
                n = n + 1;
            end
            if (halt) begin
                check(reason == `STOP_EBREAK && halt_pc == words*4, "EBREAK");
                check(n == count && stores == 2 && loads == 2, "drain");
                $display("TB PASS (100 independent MUL, 100 chained MUL, %0d retired)", n);
                $finish;
            end
        end
    end
endmodule

`default_nettype wire
