// mul_div.v - RV32M 乘除法单元（多周期 start/busy/done 握手）。
// Source: docs/Interface.md (v2.3) §4.3. Owner: B.
// 乘法：1 个执行周期（32x32 -> 64 组合乘积 + 1 拍寄存）。
// 除法：32 拍恢复余数法（无符号幅值），再按 RISC-V 规则修正符号与除零/溢出。
`default_nettype none
`include "riscv_defines.vh"

module mul_div (
    input  wire        clk,      // 全局时钟
    input  wire        rst_n,    // 全局复位（同步低有效）
    input  wire        start,    // 空闲时接受一次请求
    input  wire [2:0]  md_op,    // 乘除法操作码 (MD_MUL ~ MD_REMU)
    input  wire [31:0] src_a,    // 被乘数 / 被除数（前递后）
    input  wire [31:0] src_b,    // 乘数 / 除数（前递后）
    output wire        busy,     // 运算进行中；完成拍为 0
    output wire        done,     // 完成脉冲（恰好 1 拍，result 有效）
    output reg  [31:0] result    // 32 位结果（含除零与有符号溢出规范）
);

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_MUL  = 2'd1;
    localparam [1:0] S_DIV  = 2'd2;
    localparam [1:0] S_DONE = 2'd3;

    reg [1:0]  state;
    reg [2:0]  op_q;         // 锁存的运算类型
    reg [31:0] a_q, b_q;     // 锁存的操作数
    reg [31:0] quo;          // 除法：商移位寄存器（初值为 |被除数|）
    reg [31:0] div;          // 除法：|除数|
    reg [32:0] rem;          // 除法：余数（33 位，含移位进位）
    reg [5:0]  cnt;          // 除法迭代计数 0..31

    // 输入侧类型判断：MD_MUL/MULH/MULHSU/MULHU 走乘法通路。
    wire is_mul_in   = (md_op != `MD_DIV) && (md_op != `MD_DIVU) &&
                       (md_op != `MD_REM) && (md_op != `MD_REMU);
    wire is_signed_in = (md_op == `MD_DIV) || (md_op == `MD_REM);

    // 有符号除法的幅值（注意 32'h8000_0000 取负仍为自身，属正常补码行为）。
    wire [31:0] src_a_mag = src_a[31] ? (~src_a + 32'd1) : src_a;
    wire [31:0] src_b_mag = src_b[31] ? (~src_b + 32'd1) : src_b;

    // 64 位乘积：三种符号组合各一条，按 op_q 选择。
    wire signed [63:0] prod_ss = $signed(a_q) * $signed(b_q);          // 有符号 x 有符号
    wire signed [63:0] prod_su = $signed(a_q) * $signed({1'b0, b_q});  // 有符号 x 无符号
    wire        [63:0] prod_uu = a_q * b_q;                            // 无符号 x 无符号

    reg [63:0] prod_sel;
    always @* begin
        case (op_q)
            `MD_MUL, `MD_MULH: prod_sel = prod_ss;
            `MD_MULHSU:        prod_sel = prod_su;
            default:           prod_sel = prod_uu;   // MD_MULHU
        endcase
    end

    // 一周期的恢复余数迭代：余数左移并入被除数最高位，够减则置商位。
    wire [32:0] rem_shift = {rem[31:0], quo[31]};
    wire [31:0] quo_shift = {quo[30:0], 1'b0};
    wire        ge        = (rem_shift >= {1'b0, div});
    wire [32:0] rem_nxt   = ge ? (rem_shift - {1'b0, div}) : rem_shift;
    wire [31:0] quo_nxt   = ge ? (quo_shift | 32'd1) : quo_shift;

    // 除法收尾：按 RISC-V 规范处理除零、有符号溢出与符号修正。
    function [31:0] div_result;
        input [2:0]  op;
        input [31:0] a;
        input [31:0] b;
        input [31:0] q;   // 幅值商
        input [31:0] r;   // 幅值余数
        begin
            case (op)
                `MD_DIV: begin
                    if (b == 32'd0)
                        div_result = 32'hFFFF_FFFF;                       // 除零：商 = -1
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        div_result = 32'h8000_0000;                       // 溢出：-2^31 / -1
                    else
                        div_result = (a[31] ^ b[31]) ? (~q + 32'd1) : q;  // 向零截断
                end
                `MD_REM: begin
                    if (b == 32'd0)
                        div_result = a;                                   // 除零：余数 = 被除数
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        div_result = 32'd0;                               // 溢出：余数 = 0
                    else
                        div_result = a[31] ? (~r + 32'd1) : r;            // 余数符号随被除数
                end
                `MD_DIVU: div_result = (b == 32'd0) ? 32'hFFFF_FFFF : q;  // 无符号除零：-1
                `MD_REMU: div_result = (b == 32'd0) ? a : r;              // 无符号除零：被除数
                default:  div_result = 32'd0;
            endcase
        end
    endfunction

    assign busy = (state == S_MUL) || (state == S_DIV);
    assign done = (state == S_DONE);

    always @(posedge clk) begin
        if (!rst_n) begin
            state  <= S_IDLE;
            op_q   <= 3'd0;
            a_q    <= 32'd0;
            b_q    <= 32'd0;
            quo    <= 32'd0;
            div    <= 32'd0;
            rem    <= 33'd0;
            cnt    <= 6'd0;
            result <= 32'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (start) begin
                        op_q <= md_op;
                        a_q  <= src_a;
                        b_q  <= src_b;
                        cnt  <= 6'd0;
                        rem  <= 33'd0;
                        if (is_mul_in) begin
                            state <= S_MUL;
                        end else begin
                            // 有符号除法取幅值运算，最后按符号修正。
                            quo <= is_signed_in ? src_a_mag : src_a;
                            div <= is_signed_in ? src_b_mag : src_b;
                            state <= S_DIV;
                        end
                    end
                end
                S_MUL: begin
                    // MUL 取低 32 位，MULH/MULHSU/MULHU 取高 32 位。
                    result <= (op_q == `MD_MUL) ? prod_sel[31:0] : prod_sel[63:32];
                    state  <= S_DONE;
                end
                S_DIV: begin
                    rem <= rem_nxt;
                    quo <= quo_nxt;
                    if (cnt == 6'd31) begin
                        result <= div_result(op_q, a_q, b_q, quo_nxt, rem_nxt[31:0]);
                        state  <= S_DONE;
                    end else begin
                        cnt <= cnt + 6'd1;
                    end
                end
                S_DONE: begin
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
