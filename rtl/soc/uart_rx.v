// uart_rx.v - 8N1, sampling at the center of each bit. CLKS_PER_BIT >= 2.
`default_nettype none
module uart_rx #(
    parameter integer CLKS_PER_BIT = 434
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        frame_error
);
    localparam integer W = $clog2(CLKS_PER_BIT);
    localparam [W-1:0] PERIOD = CLKS_PER_BIT - 1;
    localparam [W-1:0] HALF = CLKS_PER_BIT / 2 - 1;
    localparam [1:0] IDLE = 0, START = 1, DATA = 2, STOP = 3;
    (* ASYNC_REG = "TRUE" *) reg [1:0] rx_sync;
    reg rx_prev;
    reg [1:0] state;
    reg [W-1:0] ticks;
    reg [2:0] bit_idx;

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_sync <= 2'b11;
            rx_prev <= 1'b1;
        end else begin
            rx_sync <= {rx_sync[0], rx};
            rx_prev <= rx_sync[1];
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            ticks <= 0;
            bit_idx <= 0;
            data <= 0;
            valid <= 0;
            frame_error <= 0;
        end else begin
            valid <= 0;
            frame_error <= 0;
            if (state == IDLE) begin
                if (rx_prev && !rx_sync[1]) begin
                    ticks <= HALF;
                    state <= START;
                end
            end else if (ticks != 0) begin
                ticks <= ticks - 1'b1;
            end else begin
                ticks <= PERIOD;
                case (state)
                    START: begin
                        // Ignore glitches that end before the start-bit center.
                        state <= rx_sync[1] ? IDLE : DATA;
                        bit_idx <= 0;
                    end
                    DATA: begin
                        data[bit_idx] <= rx_sync[1];
                        bit_idx <= bit_idx + 1'b1;
                        if (bit_idx == 7) state <= STOP;
                    end
                    STOP: begin
                        valid <= rx_sync[1];
                        frame_error <= !rx_sync[1];
                        state <= IDLE;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
