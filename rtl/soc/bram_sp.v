// bram_sp.v - single-port synchronous BRAM wrapper (byte-write).
// Source: docs/Interface.md (v2.3) §6.1.

`default_nettype none

module bram_sp #(
    parameter integer ADDR_W   = 12,          // 字数 = 2^ADDR_W
    parameter         INIT_FILE = ""          // 空串则不初始化
) (
    input  wire                clk,
    input  wire                en,            // 片选
    input  wire [3:0]          we,            // 字节写掩码
    input  wire [31:0]         addr,          // 字节地址
    input  wire [31:0]         wdata,
    output reg  [31:0]         rdata
);

    localparam integer WORDS = (1 << ADDR_W) ;

    (* ram_style = "block" *)
    reg [31:0] mem[0:WORDS-1];

    integer i;

    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    always @(posedge clk) begin
        if (en) begin
            if (|we) begin                              //掩码操作
                for (i = 0; i < 4; i = i + 1) begin
                    if (we[i]) begin
                        mem[addr[ADDR_W+1:2]][i*8 +: 8] <= wdata[i*8 +: 8];
                    end
                end
            end else begin
                rdata <= mem[addr[ADDR_W+1:2]];     //1个字占4个字节，故对应地址右移2位
            end
        end
    end

endmodule

`default_nettype wire