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

    // 每个存储单元是一个 32 位字。提示综合工具使用 FPGA 的块 RAM。
    (* ram_style = "block" *)
    reg [31:0] mem[0:WORDS-1];

    integer i;

    // 指定文件时，从十六进制镜像加载存储器初值。
    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    // 单端口在时钟上升沿处理读或写。未使能或正在写入时，rdata 保持原值。
    // addr 是字节地址。每字占 4 字节，addr[ADDR_W+1:2] 用来选字。
    always @(posedge clk) begin
        if (en) begin
            if (|we) begin
                // we[i] 为 1 时写入 wdata 的第 i 个字节，we[0] 对应最低字节。
                for (i = 0; i < 4; i = i + 1) begin
                    if (we[i]) begin
                        mem[addr[ADDR_W+1:2]][i*8 +: 8] <= wdata[i*8 +: 8];
                    end
                end
            end else begin
                // we 全为 0 时读取整个字，rdata 在上升沿后更新。
                rdata <= mem[addr[ADDR_W+1:2]];
            end
        end
    end

endmodule

`default_nettype wire
