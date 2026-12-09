// seg_scan.v - 4-digit seven-segment scan driver (Basys3, common-anode).
// Source: docs/Interface.md (v2.3) §6.3.
// Owner: C.
//
// 输入 val[15:0] 为 4 位十六进制数：
//   val[3:0]   -> an[0]（最右位）
//   val[7:4]   -> an[1]
//   val[11:8]  -> an[2]
//   val[15:12] -> an[3]（最左位）
// 输出：an 低有效位选，seg 低有效段码 {g,f,e,d,c,b,a}，dp 低有效（固定 1 = 关闭）。
//
// 扫描分频：每位刷新率 SCAN_HZ，全帧 4*SCAN_HZ。
// 100 MHz / 1000 Hz = 100000 拍/位，SCAN_W 必须满足 2^SCAN_W > SCAN_DIV。
`default_nettype none

module seg_scan #(
    parameter integer CLK_HZ  = 100_000_000,
    parameter integer SCAN_HZ = 1_000,          // 每位刷新率
    parameter integer SCAN_W  = 17              // 100000 < 2^17，改 CLK_HZ/SCAN_HZ 时同步调整
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [15:0] val,                     // 4 位十六进制
    output reg  [3:0] an,                       // 低有效位选
    output reg  [6:0] seg,                      // 低有效段码
    output wire       dp                        // 低有效，固定关闭
);

    localparam integer SCAN_DIV = CLK_HZ / SCAN_HZ;

    // 扫描计数 + 位索引
    reg [SCAN_W-1:0] scan_cnt;
    reg [1:0]        dig_idx;

    always @(posedge clk) begin
        if (!rst_n) begin
            scan_cnt <= {SCAN_W{1'b0}};
            dig_idx  <= 2'd0;
        end else if (scan_cnt == SCAN_DIV - 1) begin
            scan_cnt <= {SCAN_W{1'b0}};
            dig_idx  <= dig_idx + 2'd1;
        end else begin
            scan_cnt <= scan_cnt + 1'b1;
        end
    end

    // 当前位对应的十六进制数
    reg [3:0] cur_nibble;

    always @* begin
        case (dig_idx)
            2'd0:    cur_nibble = val[3:0];
            2'd1:    cur_nibble = val[7:4];
            2'd2:    cur_nibble = val[11:8];
            default: cur_nibble = val[15:12];
        endcase
    end

    // 十六进制 -> 七段译码（共阳/低有效，位序 {g,f,e,d,c,b,a}）
    function [6:0] hex7seg;
        input [3:0] v;
        begin
            case (v)
                4'h0: hex7seg = 7'b1000000;
                4'h1: hex7seg = 7'b1111001;
                4'h2: hex7seg = 7'b0100100;
                4'h3: hex7seg = 7'b0110000;
                4'h4: hex7seg = 7'b0011001;
                4'h5: hex7seg = 7'b0010010;
                4'h6: hex7seg = 7'b0000010;
                4'h7: hex7seg = 7'b1111000;
                4'h8: hex7seg = 7'b0000000;
                4'h9: hex7seg = 7'b0010000;
                4'hA: hex7seg = 7'b0001000;
                4'hB: hex7seg = 7'b0000011;
                4'hC: hex7seg = 7'b1000110;
                4'hD: hex7seg = 7'b0100001;
                4'hE: hex7seg = 7'b0000110;
                4'hF: hex7seg = 7'b0001110;
            endcase
        end
    endfunction

    // 输出：由已寄存的 dig_idx 组合译码
    always @(*) begin
        an  = ~(4'b0001 << dig_idx);
        seg = hex7seg(cur_nibble);
    end

    assign dp = 1'b1;

endmodule

`default_nettype wire