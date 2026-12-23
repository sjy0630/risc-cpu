// tb_uart.v - bit-level UART and MMIO checks. No loopback clock assumptions:
// drive RX at the pin and check each TX bit for its full nominal duration.
`default_nettype none
module tb_uart;
    parameter integer CLKS_PER_BIT = 434;
    localparam [31:0] RXDATA = 32'h4000_0010, TXDATA = 32'h4000_0014,
                      STATUS = 32'h4000_0018, CTRL = 32'h4000_001c,
                      BOOT_CTRL = 32'h4000_0020;
    reg clk = 0, rst_n = 0, rx = 1;
    reg [31:0] raddr = 0, waddr = 0, wdata = 0;
    reg en = 0, re = 0;
    reg [3:0] we = 0;
    wire [31:0] rdata;
    wire tx, locked, pending, idle;
    integer errors = 0;
    integer i, j;
    always #10 clk = !clk;

    uart_mmio #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut (
        .clk(clk), .rst_n(rst_n), .uart_rx(rx), .uart_tx(tx),
        .dmem_addr(raddr), .wr_addr(waddr), .dmem_en(en), .dmem_re(re),
        .dmem_we(we), .dmem_wdata(wdata), .dmem_rdata(rdata),
        .boot_locked(locked), .reset_pending(pending), .tx_idle(idle)
    );

    // Tasks enter and leave on falling edges, with one transaction per cycle.
    task write_word;
        input [31:0] addr, data;
        input [3:0] mask;
        begin
            en = 1; waddr = addr; wdata = data; we = mask;
            @(negedge clk);
            en = 0; we = 0;
        end
    endtask
    task check_read;
        input [31:0] addr, expected;
        begin
            en = 1; raddr = addr; re = 1;
            @(negedge clk);
            en = 0; re = 0;
            if (rdata !== expected) begin
                $display("FAIL %t read %h = %h, expected %h", $time, addr, rdata, expected);
                errors = errors + 1;
            end
        end
    endtask
    task send_rx;
        input [7:0] value;
        input stop;
        integer k;
        begin
            rx = 0;
            repeat (CLKS_PER_BIT) @(negedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rx = value[k];
                repeat (CLKS_PER_BIT) @(negedge clk);
            end
            rx = stop;
            repeat (CLKS_PER_BIT) @(negedge clk);
            rx = 1;
        end
    endtask
    task expect_tx;
        input [7:0] value;
        reg [9:0] bits;
        integer k;
        begin
            bits = {1'b1, value, 1'b0};
            for (k = 0; k < 10; k = k + 1) begin
                repeat (CLKS_PER_BIT) begin
                    if (tx !== bits[k] || idle !== 0) begin
                        $display("FAIL %t byte %h bit %d tx=%b idle=%b", $time, value, k, tx, idle);
                        $finish;
                    end
                    @(negedge clk);
                end
            end
        end
    endtask

    initial begin
        repeat (CLKS_PER_BIT * 600 + 1000) @(posedge clk);
        $display("TIMEOUT tb_uart");
        $finish;
    end
    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        check_read(STATUS, 32'h12);
        check_read(RXDATA, 0);
        check_read(TXDATA, 0);
        check_read(CTRL, 0);
        check_read(32'h4000_0118, 0);
        write_word(BOOT_CTRL, 3, 4'h1);
        write_word(BOOT_CTRL + 1, 3, 4'hf);
        check_read(BOOT_CTRL, 0);
        write_word(BOOT_CTRL, 1, 4'hf);
        write_word(BOOT_CTRL, 0, 4'hf);
        check_read(BOOT_CTRL, 1);
        if (locked !== 1) errors = errors + 1;

        // A short low pulse is not a start bit. A bad stop is sticky but
        // discards the byte. A simultaneous W1C cannot hide the new error.
        rx = 0;
        repeat (CLKS_PER_BIT / 4) @(negedge clk);
        rx = 1;
        repeat (CLKS_PER_BIT * 11) @(negedge clk);
        check_read(STATUS, 32'h12);
        fork
            send_rx(8'h55, 0);
            begin
                @(posedge dut.rx_frame_error);
                @(negedge clk);
                write_word(CTRL, 8, 4'hf);
            end
        join
        check_read(STATUS, 32'h1a);
        write_word(CTRL, 0, 4'hf);
        write_word(CTRL, 8, 4'h1);
        check_read(STATUS, 32'h1a);
        write_word(CTRL, 8, 4'hf);
        check_read(STATUS, 32'h12);

        // The empty read cannot consume a byte arriving on this edge.
        fork
            send_rx(8'haa, 1);
            begin
                @(posedge dut.rx_valid);
                @(negedge clk);
                check_read(RXDATA, 0);
            end
        join
        check_read(STATUS, 32'h13);
        check_read(RXDATA, 32'haa);
        repeat (3) @(negedge clk);
        if (rdata !== 32'haa) errors = errors + 1;
        check_read(STATUS, 32'h12);

        // At capacity a read frees one slot for the incoming byte. The next
        // arrival without a read must preserve the 16 older bytes.
        for (i = 0; i < 16; i = i + 1) send_rx(i[7:0], 1);
        fork
            send_rx(8'hff, 1);
            begin
                @(posedge dut.rx_valid);
                @(negedge clk);
                check_read(RXDATA, 0);
            end
        join
        check_read(STATUS, 32'h13);
        send_rx(8'hee, 1);
        check_read(STATUS, 32'h17);
        write_word(CTRL, 4, 4'hf);
        check_read(STATUS, 32'h13);
        for (i = 1; i < 16; i = i + 1) check_read(RXDATA, i);
        check_read(RXDATA, 32'hff);
        check_read(STATUS, 32'h12);

        // One character in the serializer, 16 queued. No room for a 17th.
        // A reset request blocks all later writes, even once space opens.
        write_word(TXDATA, 32'h66, 4'h3);
        check_read(STATUS, 32'h12);
        fork
            begin
                write_word(TXDATA, 32'h55, 4'hf);
                for (i = 0; i < 16; i = i + 1) write_word(TXDATA, i, 4'hf);
                check_read(STATUS, 0);
                write_word(TXDATA, 32'hee, 4'hf);
                write_word(BOOT_CTRL, 2, 4'hf);
                check_read(BOOT_CTRL, 3);
                repeat (CLKS_PER_BIT * 11) @(negedge clk);
                check_read(STATUS, 2);
                write_word(TXDATA, 32'hff, 4'hf);
            end
            begin
                @(negedge tx);
                @(negedge clk);
                expect_tx(8'h55);
                for (j = 0; j < 16; j = j + 1) expect_tx(j[7:0]);
                if (idle !== 1 || tx !== 1 || pending !== 1) errors = errors + 1;
            end
        join
        check_read(STATUS, 32'h12);
        rst_n = 0;
        repeat (2) @(negedge clk);
        rst_n = 1;
        check_read(BOOT_CTRL, 0);

        // A hardware reset interrupts active output and clears pending data.
        write_word(TXDATA, 0, 4'hf);
        write_word(TXDATA, 32'hff, 4'hf);
        if (tx !== 0) errors = errors + 1;
        rst_n = 0;
        @(negedge clk);
        if (tx !== 1 || idle !== 1) errors = errors + 1;
        rst_n = 1;
        check_read(STATUS, 32'h12);
        if (errors == 0) $display("TB PASS (UART, %0d clocks/bit)", CLKS_PER_BIT);
        else $display("TB FAIL (UART, %0d errors)", errors);
        $finish;
    end
endmodule
`default_nettype wire
