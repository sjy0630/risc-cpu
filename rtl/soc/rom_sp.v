// rom_sp.v - single-port synchronous ROM wrapper for IMEM.
// Source: docs/Interface.md (v2.3) §6.1. Owner: C.
// 时序与 bram_sp 的读通路一致：上升沿锁存地址，下一拍输出数据；en=0 时 rdata 保持。
`default_nettype none

module rom_sp #(
    parameter integer ADDR_W    = 12,
    parameter         INIT_FILE = ""
) (
    input  wire        clk,
    input  wire        en,
    input  wire [31:0] addr,
    output reg  [31:0] rdata
);

    localparam integer WORDS = (1 << ADDR_W);

    (* rom_style = "block" *)
    reg [31:0] mem [0:WORDS-1];

    // 指定文件时，从十六进制镜像加载存储器初值。
    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    always @(posedge clk) begin
        if (en) begin
            rdata <= mem[addr[ADDR_W+1:2]];
        end
    end

endmodule

`default_nettype wire