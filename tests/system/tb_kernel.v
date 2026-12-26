// Run scripts/test_kernel.py. Preloading the test program and using a short
// ROM jump stub isolates runtime behavior from the UART image download protocol.
`timescale 1ns/1ps
`default_nettype none
`include "riscv_defines.vh"
`define GPR dut.u_cpu.u_id.u_regfile.regs
`define UART dut.g_boot.u_uart

module tb_kernel;
    localparam integer BIT_CLKS = 434;
    reg clk = 0, rst = 1, rx = 1;
    reg [15:0] sw = 16'h1234;
    wire tx;
    wire [15:0] led;
    integer cycles = 0, traps = 0, returns = 0, restored = 0, switches = 0;
    integer tx_count = 0, rx_count = 0, clears = 0;
    reg guard_case, frame_case, serial_case, pending_seen = 0, reset_seen = 0;
    reg [31:0] damaged_frame;
    reg [3:0] saved = 0, seen = 0;
    reg [31:0] shadow [0:127];
    integer i, pid, prev = -1;
    always #10 clk = ~clk;
    soc_top #(.CLK_HZ(50000000), .ENABLE_CSR(1), .ENABLE_UART_BOOT(1),
              .ENABLE_M(1), .BPU_MODE(2),
              .UART_CLKS_PER_BIT(BIT_CLKS), .RESET_PC(32'h10000),
              .DMEM_FILE("dmem.hex")) dut (
        .clk(clk), .rst(rst), .sw(sw), .btn(4'b0), .led(led),
        .seg(), .an(), .dp(), .uart_rx(rx), .uart_tx(tx)
    );

    task send_byte;
        input [7:0] data;
        input good_stop;
        integer b;
        begin
            @(negedge clk);
            rx = 0;
            repeat (BIT_CLKS) @(negedge clk);
            for (b = 0; b < 8; b = b + 1) begin
                rx = data[b];
                repeat (BIT_CLKS) @(negedge clk);
            end
            rx = good_stop;
            repeat (BIT_CLKS) @(negedge clk);
            rx = 1;
        end
    endtask

    initial begin
        serial_case = $test$plusargs("serial");
        guard_case = $test$plusargs("guard");
        frame_case = $test$plusargs("frame");
        if (serial_case) sw = 16'hcafe;
        $readmemh("imem.hex", dut.g_boot.u_imem.mem);
        dut.g_boot.u_rom.mem[0] = 32'h400002b7;  // lui t0,0x40000
        dut.g_boot.u_rom.mem[1] = 32'h00100313;  // li t1,1
        dut.g_boot.u_rom.mem[2] = 32'h0262a023;  // sw t1,32(t0) (lock)
        // The write takes effect at the MEM edge. As in Boot, read back
        // BOOT_CTRL before redirecting IF to the protected image.
        dut.g_boot.u_rom.mem[3] = 32'h0202a303;  // lw t1,32(t0)
        dut.g_boot.u_rom.mem[4] = 32'h00030063;  // beq t1,zero,.
        dut.g_boot.u_rom.mem[5] = 32'h00000067;  // jalr x0,0(x0)
        repeat (5) @(negedge clk);
        rst = 0;
        if (guard_case) begin
            wait (dut.u_cpu.debug_trap_valid);
            @(negedge clk);
            dut.u_dmem.mem[32'h2c00 >> 2] = 0; // PID 0 low guard, after init
        end else if (frame_case) begin
            wait (dut.u_cpu.debug_trap_valid);
            damaged_frame = `GPR[2] - 128;
            // Saving mepc is the last write to this frame. Corrupt x8 only
            // after that write, so the normal restoration checker can see it.
            @(posedge clk);
            while (!(dut.dmem_we == 15 && dut.dmem_st_addr == damaged_frame))
                @(posedge clk);
            @(negedge clk);
            dut.u_dmem.mem[(damaged_frame >> 2) + 8] = shadow[8] ^ 32'd1;
        end else if (serial_case) begin
            wait (led == 16'hb101);
            send_byte(8'hff, 1);
            wait (led == 16'hb102);
            send_byte(8'h5a, 0);
        end
    end

    // Determine the slot from pre-ECALL or restored sp, allowing the initial
    // top-of-stack value one byte beyond the slot. Never depend on TCB layout.
    function integer stack_pid;
        input [31:0] sp;
        begin
            if (^sp === 1'bx || sp[3:0] != 0 || sp < 32'h2c90 || sp > 32'h3c00)
                $fatal(1, "invalid task sp %h", sp);
            stack_pid = (sp - 32'h2c01) >> 10;
        end
    endfunction

    always @(posedge clk) begin
        cycles = cycles + 1;
        if (cycles > 300000) $fatal(1, "TIMEOUT pc=%h led=%h", dut.u_cpu.ex_pc, led);
        if (dut.rst_n && dut.u_cpu.debug_trap_valid) begin
            traps = traps + 1;
            pid = stack_pid(`GPR[2]);
            if (dut.u_cpu.debug_trap_cause !== 11 || saved[pid]) $fatal(1, "nested trap");
            saved[pid] = 1;
            shadow[pid*32] = dut.u_cpu.debug_trap_pc + 4;
            for (i = 1; i < 32; i = i + 1) shadow[pid*32+i] = `GPR[i];
            if (`GPR[17] == 0 && pid != 0) saved[pid] = 0; // EXIT
            if (`GPR[17] == 13 && pid == 0 && `GPR[10] > 0 && `GPR[10] < 4)
                saved[`GPR[10]] = 0; // KILL invalidates the old slot
        end

        if (dut.rst_n && dut.u_cpu.ex_fire && dut.u_cpu.u_ex.ex_is_mret) begin
            returns = returns + 1;
            pid = stack_pid(`GPR[2]);
            seen[pid] = 1;
            if (prev >= 0 && prev != pid) switches = switches + 1;
            prev = pid;
            if (saved[pid]) begin
                restored = restored + 1;
                if (dut.u_cpu.u_ex.mepc !== shadow[pid*32])
                    $fatal(1, "pid %0d wrong return pc %h, expected %h",
                           pid, dut.u_cpu.u_ex.mepc, shadow[pid*32]);
                for (i = 1; i < 32; i = i + 1) begin
                    if (i != 10 && !(i == 11 && (shadow[pid*32+17] == 5 ||
                                                shadow[pid*32+17] == 10)))
                        if (`GPR[i] !== shadow[pid*32+i]) begin
                            if (frame_case && pid == 0 && i == 8 && restored == 1 &&
                                (`GPR[i] ^ shadow[8]) === 32'd1) begin
                                $display("TB PASS frame detected injected PID0 x8 error cycles=%0d",
                                         cycles);
                                $finish;
                            end
                            $fatal(1, "pid %0d x%0d changed: %h != %h",
                                   pid, i, `GPR[i], shadow[pid*32+i]);
                        end
                end
                if (frame_case) $fatal(1, "injected mismatch went undetected");
                saved[pid] = 0;
            end else if (`GPR[2] !== 32'h3000 + pid*1024)
                $fatal(1, "bad initial stack pid=%0d sp=%h", pid, `GPR[2]);
        end

        if (dut.rst_n && dut.u_cpu.halt) begin
            if (dut.u_cpu.halt_reason !== `STOP_EBREAK || serial_case)
                $fatal(1, "halt pc=%h reason=%d led=%h", dut.u_cpu.halt_pc,
                       dut.u_cpu.halt_reason, led);
            if (guard_case) begin
                if (led !== 16'he000 || traps != 1 || returns != 1)
                    $fatal(1, "PID 0 guard fault not diagnosed, LED=%h", led);
                $display("TB PASS guard PID0 sentinel detected, cycles=%0d", cycles);
            end else begin
                if (led !== 16'h7777 || `GPR[10] !== 42 || seen != 15 ||
                    saved != 0 || switches < 12 || restored < 50 || traps != returns - 1)
                    $fatal(1, "tasks fail LED=%h a0=%h slots=%b saved=%b traps=%0d returns=%0d",
                           led, `GPR[10], seen, saved, traps, returns);
                $display("TB PASS tasks cycles=%0d traps=%0d restored=%0d switches=%0d",
                         cycles, traps, restored, switches);
            end
            $finish;
        end
    end

    // Observe actual FIFO transactions and the delayed software reset. Check
    // that a full FIFO never loses a write and a framing error is cleared once.
    always @(posedge clk) if (serial_case) begin
        if (dut.rst_n && `UART.tx_pop) begin
            if (tx_count > 21 || `UART.tx_head !== (tx_count < 21 ? 65 + tx_count : 126))
                $fatal(1, "bad UART TX byte %0d", tx_count);
            tx_count = tx_count + 1;
        end
        if (dut.rst_n && `UART.rx_pop) rx_count = rx_count + 1;
        if (dut.rst_n && `UART.clear_errors && dut.dmem_wdata == 8) clears = clears + 1;
        if (dut.reset_pending && !dut.tx_idle) pending_seen = 1;
        if (dut.reset_pending && !dut.rst_n) begin
            if (!pending_seen || !dut.tx_idle || led !== 16'h7777 ||
                tx_count != 22 || rx_count != 1 || clears != 1 || `UART.framing)
                $fatal(1, "reboot tx=%0d rx=%0d clears=%0d", tx_count, rx_count, clears);
            reset_seen = 1;
        end
        if (reset_seen && dut.rst_n && dut.imem_en) begin
            if (dut.boot_locked !== 0 || dut.reset_pending !== 0 ||
                dut.imem_addr !== 32'h10000 || led !== 0)
                $fatal(1, "soft reset failed to return to the boot ROM");
            $display("TB PASS serial TX full, RX wait, framing, reboot cycles=%0d", cycles);
            $finish;
        end
    end
endmodule
`undef GPR
`undef UART
`default_nettype wire
