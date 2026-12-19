// tb_top.v - 四种配置执行同一段程序。用退休事件、总线和停机信息检查整核。
`default_nettype none
`include "riscv_defines.vh"

module tb_top;
    reg clk = 0;
    always #5 clk = ~clk;
    wire [3:0] done, failed;

    cpu_case #(.FWD(1), .BPU(0)) baseline (clk, done[0], failed[0]);
    cpu_case #(.FWD(0), .BPU(0)) no_fwd   (clk, done[1], failed[1]);
    cpu_case #(.FWD(1), .BPU(1)) one_bit  (clk, done[2], failed[2]);
    cpu_case #(.FWD(1), .BPU(2), .EXT(1)) full_core (clk, done[3], failed[3]);

    initial begin
        repeat (1200) begin
            @(negedge clk);
            if (&done) begin
                if (failed === 4'b0000) $display("TB PASS (4 CPU configurations)");
                else $display("TB FAIL cases=%b", failed);
                $finish;
            end
        end
        if (done !== 4'b1111) $display("TB TIMEOUT done=%b", done);
        $finish;
    end
endmodule

module cpu_case #(
    parameter integer FWD = 1, BPU = 0, EXT = 0
) (
    input wire clk,
    output reg done, failed
);
    reg rst_n = 0;
    wire [31:0] ia, da, store_addr, wd, halt_pc, pc, trap_pc, cause, wb_data;
    wire [4:0] wb_rd;
    wire [3:0] mask;
    wire [2:0] reason;
    wire ie, de, re, halt, retire, we, trap;
    reg [31:0] rom [0:63];
    reg [31:0] ram [0:15];
    reg [31:0] inst, data;

    cpu_top #(
        .ENABLE_FORWARDING(FWD), .BPU_MODE(BPU), .ENABLE_M(EXT), .ENABLE_CSR(EXT)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(ia), .imem_en(ie), .imem_rdata(inst),
        .dmem_addr(da), .dmem_st_addr(store_addr), .dmem_en(de), .dmem_re(re), .dmem_we(mask),
        .dmem_wdata(wd), .dmem_rdata(data),
        .halt(halt), .halt_reason(reason), .halt_pc(halt_pc),
        .debug_wb_valid(retire), .debug_wb_pc(pc), .debug_wb_rf_we(we),
        .debug_wb_rf_wnum(wb_rd), .debug_wb_rf_wdata(wb_data),
        .debug_trap_valid(trap), .debug_trap_pc(trap_pc), .debug_trap_cause(cause)
    );

    task check;
        input ok;
        input [8*48-1:0] label;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL %m %0s at t=%0t pc=%h", label, $time, pc);
                failed = 1;
            end
        end
    endtask

    // 同步读，禁用保持。监视 EX 和 MEM 两个请求源，防止仲裁掩盖冲突。
    integer lane, retired, stores, traps, loads, stalls, predictions;
    always @(posedge clk) begin
        if (ie) inst <= rom[ia[7:2]];
        if (!rst_n) begin
            retired = 0;
            stores = 0;
            traps = 0;
            loads = 0;
            stalls = 0;
            predictions = 0;
        end else begin
            check(!(dut.ex_load_en && dut.u_mem.store_en), "DMEM contention");
            check(!we || (retire && wb_rd != 0), "invalid WB write");
            check(!halt || !(ie || de || we || retire || trap), "activity after halt");
            if (retire) retired = retired + 1;
            if (dut.stall_id) stalls = stalls + 1;
            if (dut.ex_bpu_update_en && dut.ex_actual_taken && !dut.ex_redirect_en)
                predictions = predictions + 1;
            if (trap) begin
                check(!retire && trap_pc == 28 && cause == 11, "ECALL");
                traps = traps + 1;
            end
            if (de && re) begin
                loads = loads + 1;
                data <= ram[da[5:2]];
            end
            if (de && |mask) begin
                check(da === store_addr, "Store address decode");
                stores = stores + 1;
                for (lane = 0; lane < 4; lane = lane + 1)
                    if (mask[lane]) ram[da[5:2]][lane*8 +: 8] <= wd[lane*8 +: 8];
            end
        end
    end

    integer i;
    task reset_case;
        begin
            rst_n = 0;
            repeat (2) @(negedge clk);
            for (i=0; i<64; i=i+1) rom[i] = `INST_NOP;
            for (i=0; i<16; i=i+1) ram[i] = 0;
        end
    endtask

    task run_until_halt;
        input [2:0] expected_reason;
        input [31:0] expected_pc;
        begin
            rst_n = 1;
            wait (halt === 1'b1);
            repeat (3) @(negedge clk);
            check(halt && reason == expected_reason && halt_pc == expected_pc, "stop reason/PC");
        end
    endtask

    task fault;
        input [31:0] instruction;
        input [2:0] expected_reason;
        begin
            reset_case;
            rom[0] = instruction;
            rom[1] = 32'h00002023; // sw x0,0(x0)
            run_until_halt(expected_reason, 0);
            check(retired == 0 && stores == 0 && loads == 0 && traps == 0, "fault side effects");
        end
    endtask

    initial begin
        done = 0;
        failed = 0;
        reset_case;
        rom[ 0] = 32'h00500093;  // addi x1,x0,5
        rom[ 1] = 32'h00708113;  // addi x2,x1,7
        rom[ 2] = 32'h00202023;  // sw x2,0(x0)
        rom[ 3] = 32'h00002183;  // lw x3,0(x0)       Store -> Load
        rom[ 4] = 32'h00302223;  // sw x3,4(x0)       Load -> Store 数据
        rom[ 5] = 32'h00402203;  // lw x4,4(x0)
        rom[ 6] = 32'h001202b3;  // add x5,x4,x1      Load -> ALU，结果 17
        rom[ 7] = 32'h00220463;  // beq x4,x2,+8
        rom[ 8] = 32'h00102023;  // sw x1,0(x0)       错误路径
        rom[ 9] = 32'h00400313;  // addi x6,x0,4
        rom[10] = 32'hfff30313;  // addi x6,x6,-1
        rom[11] = 32'hfe031ee3;  // bne x6,x0,-4      训练 BHT，再退出
        rom[12] = 32'h008003ef;  // jal x7,+8         x7 = 52
        rom[13] = 32'h00100073;  // ebreak            错误路径
        rom[14] = 32'h00538433;  // add x8,x7,x5      x8 = 69
        rom[15] = 32'h00802423;  // sw x8,8(x0)       停机前的 Store
        rom[16] = 32'h00100073;  // ebreak
        rom[17] = 32'h00002423;  // sw x0,8(x0)       停机后的 Store
        run_until_halt(`STOP_EBREAK, 64);
        check(ram[0] == 12 && ram[1] == 12 && ram[2] == 69, "forwarding / memory");
        check(retired == 20 && stores == 3 && loads == 2 && traps == 0, "retire / flush");
        if (FWD) check(stalls == 3, "two structural stalls + one load-use");
        if (BPU != 0) check(predictions > 0, "BTB hit on loop");

        reset_case;
        rom[ 0] = 32'h01000093;  // addi x1,x0,16
        rom[ 1] = 32'h00102023;  // sw x1,0(x0)
        rom[ 2] = 32'h00002103;  // lw x2,0(x0)
        rom[ 3] = 32'h00112023;  // sw x1,0(x2)       Load -> Store 地址
        rom[ 4] = 32'hfff00193;  // addi x3,x0,-1
        rom[ 5] = 32'h003008a3;  // sb x3,17(x0)
        rom[ 6] = 32'h01100203;  // lb x4,17(x0)      -1
        rom[ 7] = 32'h01104283;  // lbu x5,17(x0)     255
        rom[ 8] = 32'h00520333;  // add x6,x4,x5
        rom[ 9] = 32'h00601923;  // sh x6,18(x0)
        rom[10] = 32'h03500393;  // addi x7,x0,53
        rom[11] = 32'h00038467;  // jalr x8,0(x7)     目标 52，返回地址 48
        rom[12] = 32'h00002023;  // sw x0,0(x0)       错误路径
        rom[13] = 32'h00802a23;  // sw x8,20(x0)
        rom[14] = 32'h00100073;  // ebreak
        run_until_halt(`STOP_EBREAK, 56);
        check(ram[0] == 16 && ram[4] == 32'h00feff10 && ram[5] == 48, "byte lanes / JALR");
        check(retired == 13 && stores == 5 && loads == 3, "memory instruction counts");

        fault(32'hffffffff, `STOP_ILLEGAL);
        fault(32'h00202083, `STOP_LALIGN); // lw x1,2(x0)
        fault(32'h00002123, `STOP_SALIGN); // sw x0,2(x0)
        fault(32'h002000ef, `STOP_IALIGN); // jal x1,+2

        if (EXT) begin
            fault(32'hf1409073, `STOP_CSR); // 写只读 mhartid
            // x1 的值为 0，但编号非零，CSRRS 仍尝试写只读寄存器。
            fault(32'hf140a073, `STOP_CSR);
            reset_case;
            rom[0] = 32'hf14020f3;  // csrrs x1,mhartid,x0，合法只读
            rom[1] = 32'h305fd073;  // csrrwi x0,mtvec,31，低两位清零
            rom[2] = 32'h30502173;  // csrrs x2,mtvec,x0
            rom[3] = 32'h00202023;  // sw x2,0(x0)
            rom[4] = 32'h00100073;
            run_until_halt(`STOP_EBREAK, 16);
            check(ram[0] == 28 && retired == 4, "CSR immediate / read mask");

            reset_case;
            rom[ 0] = 32'h00600093;  // addi x1,x0,6
            rom[ 1] = 32'h00700113;  // addi x2,x0,7
            rom[ 2] = 32'h022081b3;  // mul x3,x1,x2
            rom[ 3] = 32'h0211c233;  // div x4,x3,x1
            rom[ 4] = 32'h00120293;  // addi x5,x4,1
            rom[ 5] = 32'h04000313;  // addi x6,x0,64
            rom[ 6] = 32'h30531073;  // csrw mtvec,x6
            rom[ 7] = 32'h00000073;  // ecall             跳到第 16 个字
            rom[ 8] = 32'h342023f3;  // csrr x7,mcause
            rom[ 9] = 32'h00502023;  // sw x5,0(x0)
            rom[10] = 32'h00702223;  // sw x7,4(x0)
            rom[11] = 32'h00100073;  // ebreak
            rom[16] = 32'h34102473;  // csrr x8,mepc
            rom[17] = 32'h00440413;  // addi x8,x8,4
            rom[18] = 32'h34141073;  // csrw mepc,x8
            rom[19] = 32'h30200073;  // mret
            run_until_halt(`STOP_EBREAK, 44);
            check(ram[0] == 8 && ram[1] == 11, "M result / mcause");
            check(retired == 14 && stores == 2 && traps == 1, "M / CSR retirement");
        end else begin
            fault(32'h022081b3, `STOP_ILLEGAL); // M 关闭
            fault(32'h00000073, `STOP_ILLEGAL); // CSR 关闭
        end
        done = 1;
    end
endmodule

`default_nettype wire
