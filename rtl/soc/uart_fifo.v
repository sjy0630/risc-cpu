// uart_fifo.v - 16-byte synchronous FIFO, combinational view of the current head.
// No empty bypass. The consumer samples the old head even when a full queue
// accepts a replacement at the same address on this edge.
`default_nettype none
module uart_fifo (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       push,
    input  wire [7:0] data_in,
    input  wire       pop,
    output wire [7:0] head,
    output wire       empty,
    output wire       full,
    output wire       overflow
);
    reg [7:0] mem [0:15];
    reg [3:0] rd_ptr, wr_ptr;
    reg [4:0] count;
    assign empty = count == 5'd0;
    assign full = count == 5'd16;
    assign head = empty ? 8'd0 : mem[rd_ptr];
    wire take = pop && !empty;
    wire put = push && (!full || take);
    assign overflow = push && !put;

    always @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr <= 0;
            wr_ptr <= 0;
            count <= 0;
        end else begin
            if (put) begin
                mem[wr_ptr] <= data_in;
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (take) rd_ptr <= rd_ptr + 1'b1;
            case ({put, take})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end
endmodule
`default_nettype wire
