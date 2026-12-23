// uart_mmio.v - serial I/O and Boot control, docs/UartBoot.md sections 3 and 5.
// Read selection is latched with the sampled value, including unmapped reads.
// Writes decode only the registered Store address, never the EX load address.
`default_nettype none
module uart_mmio #(
    parameter integer CLKS_PER_BIT = 434
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        uart_rx,
    output wire        uart_tx,
    input  wire [31:0] dmem_addr,
    input  wire [31:0] wr_addr,
    input  wire        dmem_en,
    input  wire        dmem_re,
    input  wire [3:0]  dmem_we,
    input  wire [31:0] dmem_wdata,
    output reg  [31:0] dmem_rdata,
    output reg         boot_locked,
    output reg         reset_pending,
    output wire        tx_idle
);
    localparam [31:0] RXDATA = 32'h4000_0010, TXDATA = 32'h4000_0014,
                      STATUS = 32'h4000_0018, CTRL = 32'h4000_001c,
                      BOOT_CTRL = 32'h4000_0020;
    wire read_req = dmem_en && dmem_re;
    wire word_write = dmem_en && (dmem_we == 4'hf);
    wire clear_errors = word_write && wr_addr == CTRL;
    wire rx_pop = read_req && dmem_addr == RXDATA;
    wire tx_push = word_write && wr_addr == TXDATA && !reset_pending;

    wire [7:0] rx_data, rx_head, tx_head;
    wire rx_valid, rx_frame_error, rx_empty, rx_overflow;
    wire tx_empty, tx_full, tx_pop, shifter_idle;
    reg overrun, framing;
    assign tx_idle = tx_empty && shifter_idle;
    wire [4:0] status = {tx_idle, framing, overrun, !tx_full, !rx_empty};

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(uart_rx),
        .data(rx_data), .valid(rx_valid), .frame_error(rx_frame_error)
    );
    uart_fifo u_rx_fifo (
        .clk(clk), .rst_n(rst_n), .push(rx_valid), .data_in(rx_data),
        .pop(rx_pop), .head(rx_head), .empty(rx_empty), .full(), .overflow(rx_overflow)
    );
    uart_fifo u_tx_fifo (
        .clk(clk), .rst_n(rst_n), .push(tx_push), .data_in(dmem_wdata[7:0]),
        .pop(tx_pop), .head(tx_head), .empty(tx_empty), .full(tx_full), .overflow()
    );
    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
        .clk(clk), .rst_n(rst_n), .data(tx_head), .valid(!tx_empty),
        .take(tx_pop), .idle(shifter_idle), .tx(uart_tx)
    );

    always @(posedge clk) begin
        if (!rst_n) begin
            dmem_rdata <= 0;
            boot_locked <= 0;
            reset_pending <= 0;
            overrun <= 0;
            framing <= 0;
        end else begin
            // Set wins over W1C if the next fault arrives on this edge.
            if (rx_overflow) overrun <= 1;
            else if (clear_errors && dmem_wdata[2]) overrun <= 0;
            if (rx_frame_error) framing <= 1;
            else if (clear_errors && dmem_wdata[3]) framing <= 0;
            if (word_write && wr_addr == BOOT_CTRL) begin
                if (dmem_wdata[0]) boot_locked <= 1;
                if (dmem_wdata[1]) reset_pending <= 1;
            end

            if (read_req) begin
                case (dmem_addr)
                    RXDATA:    dmem_rdata <= {24'b0, rx_head};
                    STATUS:    dmem_rdata <= {27'b0, status};
                    BOOT_CTRL: dmem_rdata <= {30'b0, reset_pending, boot_locked};
                    default:   dmem_rdata <= 0;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
