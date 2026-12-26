// Supplemental full-core checks for the report. Standalone testbench.
// All program words come from witness.S. The expected PC, rd and register
// values below are computed separately from the DUT. A step tagged TRAP or
// STOP is checked on the corresponding interface, not as a WB retirement.
`default_nettype none
`include "riscv_defines.vh"

module tb_report_isa;
    reg clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    wire [31:0] ia, da, store_addr, wd, halt_pc, pc, trap_pc, cause, wb_data;
    wire [4:0] wb_rd;
    wire [3:0] mask;
    wire [2:0] reason;
    wire ie, de, re, halt, retire, we, trap;
    reg [31:0] rom[0:127], ram[0:15], inst, data;

    cpu_top #(.ENABLE_FORWARDING(1), .BPU_MODE(2), .ENABLE_M(1), .ENABLE_CSR(1)) dut (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(ia), .imem_en(ie), .imem_rdata(inst),
        .dmem_addr(da), .dmem_st_addr(store_addr), .dmem_en(de), .dmem_re(re),
        .dmem_we(mask), .dmem_wdata(wd), .dmem_rdata(data),
        .halt(halt), .halt_reason(reason), .halt_pc(halt_pc),
        .debug_wb_valid(retire), .debug_wb_pc(pc), .debug_wb_rf_we(we),
        .debug_wb_rf_wnum(wb_rd), .debug_wb_rf_wdata(wb_data),
        .debug_trap_valid(trap), .debug_trap_pc(trap_pc), .debug_trap_cause(cause)
    );

    localparam WB = 0, TRAP = 1, STOP = 2;
    reg [1:0] kind[0:127];
    reg [31:0] ref_pc[0:127], ref_data[0:127];
    reg [4:0] ref_rd[0:127];
    reg [8*32-1:0] desc[0:127];
    integer total=0, seen=0, errors=0, cycles=0, retired=0, writes=0;
    integer stores=0, loads=0, traps=0, lane, i;

    task step;
        input [31:0] addr, word;
        input [1:0] tag;
        input [4:0] rd;
        input [31:0] val;
        input [8*32-1:0] mnemonic;
        begin
            rom[addr[8:2]]=word;
            ref_pc[total]=addr;
            kind[total]=tag;
            ref_rd[total]=rd;
            ref_data[total]=val;
            desc[total]=mnemonic;
            total=total+1;
        end
    endtask

    task check;
        input ok;
        input [8*52-1:0] why;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL cycle=%0d event=%0d %0s: %0s", cycles,seen,desc[seen],why);
                errors=errors+1;
            end
        end
    endtask

    initial begin
        for (i=0; i<128; i=i+1) rom[i]=0;
        for (i=0; i<16; i=i+1) ram[i]=0;
        // A store immediately after each taken jump and EBREAK must never commit.
        // An incorrect store to address 4 is caught even if its data is zero.
        rom[34]=32'h00002223;
        rom[36]=32'h00002223;
        rom[38]=32'h00002223;
        rom[40]=32'h00002223;
        rom[42]=32'h00002223;
        rom[44]=32'h00002223;
        rom[46]=32'h00002223;
        rom[49]=32'h00002223;
        rom[70]=32'h00002223;
        // Execution order. Columns: PC, instruction, event, rd (0=no write), expected result, assembly.
        step('h000, 32'hff900093, WB  , 1, 32'hfffffff9, "addi x1, x0, -7");
        step('h004, 32'h00300113, WB  , 2, 32'h00000003, "addi x2, x0, 3");
        step('h008, 32'hffff81b7, WB  , 3, 32'hffff8000, "lui x3, 0xffff8");
        step('h00c, 32'h00118193, WB  , 3, 32'hffff8001, "addi x3, x3, 1");
        step('h010, 32'h00001217, WB  , 4, 32'h00001010, "auipc x4, 0x1");
        step('h014, 32'h00308213, WB  , 4, 32'hfffffffc, "addi x4, x1, 3");
        step('h018, 32'h0030a213, WB  , 4, 32'h00000001, "slti x4, x1, 3");
        step('h01c, 32'h0030b213, WB  , 4, 32'h00000000, "sltiu x4, x1, 3");
        step('h020, 32'h0030c213, WB  , 4, 32'hfffffffa, "xori x4, x1, 3");
        step('h024, 32'h0030e213, WB  , 4, 32'hfffffffb, "ori x4, x1, 3");
        step('h028, 32'h0030f213, WB  , 4, 32'h00000001, "andi x4, x1, 3");
        step('h02c, 32'h00309213, WB  , 4, 32'hffffffc8, "slli x4, x1, 3");
        step('h030, 32'h0030d213, WB  , 4, 32'h1fffffff, "srli x4, x1, 3");
        step('h034, 32'h4030d213, WB  , 4, 32'hffffffff, "srai x4, x1, 3");
        step('h038, 32'h00208233, WB  , 4, 32'hfffffffc, "add x4, x1, x2");
        step('h03c, 32'h40208233, WB  , 4, 32'hfffffff6, "sub x4, x1, x2");
        step('h040, 32'h00209233, WB  , 4, 32'hffffffc8, "sll x4, x1, x2");
        step('h044, 32'h0020a233, WB  , 4, 32'h00000001, "slt x4, x1, x2");
        step('h048, 32'h0020b233, WB  , 4, 32'h00000000, "sltu x4, x1, x2");
        step('h04c, 32'h0020c233, WB  , 4, 32'hfffffffa, "xor x4, x1, x2");
        step('h050, 32'h0020d233, WB  , 4, 32'h1fffffff, "srl x4, x1, x2");
        step('h054, 32'h4020d233, WB  , 4, 32'hffffffff, "sra x4, x1, x2");
        step('h058, 32'h0020e233, WB  , 4, 32'hfffffffb, "or x4, x1, x2");
        step('h05c, 32'h0020f233, WB  , 4, 32'h00000001, "and x4, x1, x2");
        step('h060, 32'h00302023, WB  , 0, 32'h00000000, "sw x3, 0(x0)");
        step('h064, 32'h001000a3, WB  , 0, 32'h00000000, "sb x1, 1(x0)");
        step('h068, 32'h00301123, WB  , 0, 32'h00000000, "sh x3, 2(x0)");
        step('h06c, 32'h00100203, WB  , 4, 32'hfffffff9, "lb x4, 1(x0)");
        step('h070, 32'h00104203, WB  , 4, 32'h000000f9, "lbu x4, 1(x0)");
        step('h074, 32'h00201203, WB  , 4, 32'hffff8001, "lh x4, 2(x0)");
        step('h078, 32'h00205203, WB  , 4, 32'h00008001, "lhu x4, 2(x0)");
        step('h07c, 32'h00002203, WB  , 4, 32'h8001f901, "lw x4, 0(x0)");
        step('h080, 32'h0ff0000f, WB  , 0, 32'h00000000, "fence iorw, iorw");
        step('h084, 32'h00108463, WB  , 0, 32'h00000000, "beq x1, x1, after_beq");
        step('h08c, 32'h00209463, WB  , 0, 32'h00000000, "bne x1, x2, after_bne");
        step('h094, 32'h0020c463, WB  , 0, 32'h00000000, "blt x1, x2, after_blt");
        step('h09c, 32'h00115463, WB  , 0, 32'h00000000, "bge x2, x1, after_bge");
        step('h0a4, 32'h00116463, WB  , 0, 32'h00000000, "bltu x2, x1, after_bltu");
        step('h0ac, 32'h0020f463, WB  , 0, 32'h00000000, "bgeu x1, x2, after_bgeu");
        step('h0b4, 32'h0080026f, WB  , 4, 32'h000000b8, "jal x4, after_jal");
        step('h0bc, 32'h0c900313, WB  , 6, 32'h000000c9, "addi x6, x0, 201");
        step('h0c0, 32'h00030267, WB  , 4, 32'h000000c4, "jalr x4, 0(x6)");
        step('h0c8, 32'h02208233, WB  , 4, 32'hffffffeb, "mul x4, x1, x2");
        step('h0cc, 32'h02209233, WB  , 4, 32'hffffffff, "mulh x4, x1, x2");
        step('h0d0, 32'h02112233, WB  , 4, 32'h00000002, "mulhsu x4, x2, x1");
        step('h0d4, 32'h0220b233, WB  , 4, 32'h00000002, "mulhu x4, x1, x2");
        step('h0d8, 32'h0220c233, WB  , 4, 32'hfffffffe, "div x4, x1, x2");
        step('h0dc, 32'h0220d233, WB  , 4, 32'h55555553, "divu x4, x1, x2");
        step('h0e0, 32'h0220e233, WB  , 4, 32'hffffffff, "rem x4, x1, x2");
        step('h0e4, 32'h0220f233, WB  , 4, 32'h00000000, "remu x4, x1, x2");
        step('h0e8, 32'h34211273, WB  , 4, 32'h00000000, "csrrw x4, mcause, x2");
        step('h0ec, 32'h3420a273, WB  , 4, 32'h00000003, "csrrs x4, mcause, x1");
        step('h0f0, 32'h34213273, WB  , 4, 32'hfffffffb, "csrrc x4, mcause, x2");
        step('h0f4, 32'h34265273, WB  , 4, 32'hfffffff8, "csrrwi x4, mcause, 12");
        step('h0f8, 32'h3421e273, WB  , 4, 32'h0000000c, "csrrsi x4, mcause, 3");
        step('h0fc, 32'h34237273, WB  , 4, 32'h0000000f, "csrrci x4, mcause, 6");
        step('h100, 32'h34202273, WB  , 4, 32'h00000009, "csrrs x4, mcause, x0");
        step('h104, 32'h18000293, WB  , 5, 32'h00000180, "addi x5, x0, 384");
        step('h108, 32'h30529073, WB  , 0, 32'h00000000, "csrrw x0, mtvec, x5");
        step('h10c, 32'h00000073, TRAP, 0, 32'h00000000, "ecall");
        step('h180, 32'h341023f3, WB  , 7, 32'h0000010c, "csrrs x7, mepc, x0");
        step('h184, 32'h00438393, WB  , 7, 32'h00000110, "addi x7, x7, 4");
        step('h188, 32'h34139073, WB  , 0, 32'h00000000, "csrrw x0, mepc, x7");
        step('h18c, 32'h30200073, WB  , 0, 32'h00000000, "mret");
        step('h110, 32'h34202273, WB  , 4, 32'h0000000b, "csrrs x4, mcause, x0");
        step('h114, 32'h00100073, STOP, 0, 32'h00000000, "ebreak");
        repeat (4) @(negedge clk);
        rst_n=1;
    end

    always @(posedge clk) begin
        if (ie) inst <= rom[ia[8:2]];
        if (rst_n) begin
            cycles=cycles+1;
            if (cycles>1500) begin $display("TB TIMEOUT"); $finish; end
            check(!we || (retire && wb_rd!=0), "illegal register write");
            check(!(trap && retire), "trap coincides with retirement");
            check(!(dut.ex_load_en && dut.u_mem.store_en), "DMEM conflict");
            if (de && re) begin
                data<=ram[da[5:2]];
                loads=loads+1;
            end
            if (de && |mask) begin
                check(da===store_addr && !re, "store bus");
                case (stores)
                    0: check(da==0 && mask==15 && wd==32'hffff8001, "SW");
                    1: check(da==1 && mask==2 && wd[15:8]==8'hf9, "SB");
                    2: check(da==2 && mask==12 && wd[31:16]==16'h8001, "SH");
                    default: check(0, "extra or wrong-path store");
                endcase
                stores=stores+1;
                for (lane=0; lane<4; lane=lane+1)
                    if (mask[lane]) ram[da[5:2]][lane*8 +: 8]<=wd[lane*8 +: 8];
            end
            if (retire) begin
                check(seen<total && kind[seen]==WB && pc==ref_pc[seen], "retired PC");
                check(we==(ref_rd[seen]!=0), "write enable");
                if (we) begin
                    check(wb_rd==ref_rd[seen] && wb_data==ref_data[seen], "rd/value");
                    writes=writes+1;
                    $display("WB   %08h x%0d=%08h %0s",pc,wb_rd,wb_data,desc[seen]);
                end else $display("WB   %08h -- %0s",pc,desc[seen]);
                retired=retired+1;
                seen=seen+1;
            end
            if (trap) begin
                check(kind[seen]==TRAP && trap_pc==ref_pc[seen] && cause==11, "trap");
                $display("TRAP %08h cause=%0d %0s",trap_pc,cause,desc[seen]);
                traps=traps+1;
                seen=seen+1;
            end
            if (halt) begin
                check(!we && !retire && !de && !trap, "activity at halt");
                check(kind[seen]==STOP && halt_pc==ref_pc[seen] && reason==`STOP_EBREAK, "halt");
                $display("STOP %08h reason=%0d %0s",halt_pc,reason,desc[seen]);
                check(seen+1==total && retired==64 && writes==51 && traps==1, "event counts");
                check(stores==3 && loads==5 && ram[0]==32'h8001f901 && ram[1]==0, "memory");
                $display("events=%0d cycles=%0d retired=%0d writes=%0d loads=%0d stores=%0d traps=%0d",
                         seen+1,cycles,retired,writes,loads,stores,traps);
                if (errors==0) $display("TB PASS (directed ISA trace)");
                else $display("TB FAIL errors=%0d",errors);
                $finish;
            end
        end
    end
endmodule
`default_nettype wire
