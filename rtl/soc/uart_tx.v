// uart_tx.v - 8N1 serializer. Load on the last edge of the stop bit to allow
// back-to-back characters. idle remains low until that edge has passed.
`default_nettype none
module uart_tx #(
    parameter integer CLKS_PER_BIT = 434
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] data,
    input  wire       valid,
    output wire       take,
    output wire       idle,
    output wire       tx
);
    localparam integer W = $clog2(CLKS_PER_BIT);
    localparam [W-1:0] PERIOD = CLKS_PER_BIT - 1;
    reg [W-1:0] ticks;
    reg [3:0] bits_left;
    reg [9:0] shift;
    assign idle = bits_left == 0;
    assign take = valid && (idle || (bits_left == 1 && ticks == 0));
    assign tx = shift[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            shift <= 10'h3ff;
            bits_left <= 0;
            ticks <= 0;
        end else if (take) begin
            shift <= {1'b1, data, 1'b0};
            bits_left <= 10;
            ticks <= PERIOD;
        end else if (!idle) begin
            if (ticks != 0) ticks <= ticks - 1'b1;
            else begin
                shift <= {1'b1, shift[9:1]};
                bits_left <= bits_left - 1'b1;
                ticks <= PERIOD;
            end
        end
    end
endmodule
`default_nettype wire
