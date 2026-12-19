// tb_soc.v - 用默认程序验证同步取指、RAM、MMIO 读源选择与板级复位。
`default_nettype none

`include "mem_init_path.vh"
module tb_soc;
    reg clk = 0, rst = 1;
    reg [15:0] sw = 16'h12fe;
    wire [15:0] led;
    wire [6:0] seg;
    wire [3:0] an;
    wire dp;

    always #5 clk = ~clk;
    soc_top #(.IMEM_FILE(`INIT_PROG_HEX), .DMEM_FILE("")) dut (
        .clk(clk), .rst(rst), .sw(sw), .btn(4'd0),
        .led(led), .seg(seg), .an(an), .dp(dp)
    );

    integer errors = 0;
    task verify;
        input [15:0] switches;
        input [15:0] expected_sum;
        begin
            sw = switches;
            repeat (60) @(negedge clk);
            if (led !== switches || dut.seg_val !== expected_sum ||
                dut.u_cpu.halt !== 1'b0 || dp !== 1'b1) begin
                $display("FAIL sw=%h led=%h sum=%h", switches, led, dut.seg_val);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        verify(16'h12fe, 16'h0110);
        verify(16'hff01, 16'h0100);
        rst = 1;
        repeat (4) @(negedge clk);
        if (led !== 0 || dut.seg_val !== 0) errors = errors + 1;
        rst = 0;
        verify(16'h0407, 16'h000b);
        if (errors == 0) $display("TB PASS (SoC)");
        else $display("TB FAIL (%0d errors)", errors);
        $finish;
    end
endmodule

`default_nettype wire
