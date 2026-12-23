// Thin simulation wrapper. All stimulus enters via external pins.
`default_nettype none
module uart_system (
    input wire clk, rst, rx, input wire [3:0] btn,
    output wire tx, locked, fetch, halted, app_we, data_we, trap, ret,
    output wire [15:0] led, display,
    output wire [31:0] pc, addr, value, sp, service
);
    soc_top #(
        .RESET_PC(32'h10000), .CLK_HZ(50000000), .ENABLE_CSR(1),
        .ENABLE_UART_BOOT(1), .UART_CLKS_PER_BIT(434),
        .BOOT_FILE("build/boot/boot_rom.hex"), .DMEM_FILE("build/boot/boot_dmem.hex")
    ) dut (
        .clk(clk), .rst(rst), .sw(16'ha372), .btn(btn),
        .led(led), .seg(), .an(), .dp(), .uart_rx(rx), .uart_tx(tx)
    );
    assign locked  = dut.boot_locked;
    assign fetch   = dut.app_fetch;
    assign app_we  = dut.app_we;
    assign data_we = dut.dmem_en && (dut.dmem_we == 4'hf) &&
                     (dut.dmem_st_addr[31:13] == 1);
    assign addr    = dut.dmem_st_addr;
    assign value   = dut.dmem_wdata;
    assign display = dut.seg_val;
    assign pc      = dut.imem_addr;
    assign halted  = dut.u_cpu.halt;
    assign trap    = dut.u_cpu.debug_trap_valid;
    assign sp      = dut.u_cpu.u_id.u_regfile.regs[2];
    assign service = dut.u_cpu.u_id.u_regfile.regs[17];
    assign ret     = dut.u_cpu.ex_fire && dut.u_cpu.u_ex.ex_is_mret;
endmodule
`default_nettype wire
