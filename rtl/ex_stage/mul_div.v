// mul_div.v - EX 接收操作数。乘法在 MEM 计算，除法在 EX 阻塞迭代。
// Source: docs/Interface.md §2.3, §4.3.
`default_nettype none
`include "riscv_defines.vh"

module mul_div (
    input  wire        clk,      // 全局时钟
    input  wire        rst_n,    // 全局复位（同步低有效）
    input  wire        start,    // 空闲时接受一次请求
    input  wire [2:0]  md_op,    // 乘除法操作码 (MD_MUL ~ MD_REMU)
    input  wire [31:0] src_a,    // 被乘数 / 被除数（前递后）
    input  wire [31:0] src_b,    // 乘数 / 除数（前递后）
    output reg         mul_valid,  // MEM 乘积与 EX/MEM 的指令对齐，可连续有效
    output wire [31:0] mul_result, // 仅送往 MEM/WB，禁止组合前递到 EX
    output wire        div_busy,   // 以下三个信号只属于 DIV[U]/REM[U]
    output wire        div_done,
    output reg  [31:0] div_result
);

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_DIV  = 2'd1;
    localparam [1:0] S_DONE = 2'd2;

    reg [1:0] state;
    wire accept = start && (state == S_IDLE);
    wire issue_mul = accept && !md_op[2];
    wire issue_div = accept && md_op[2];

    // EX 做符号/零扩展，在 EX/MEM 边沿锁存。四种操作共用一个 33×33 乘法器。
    // MUL 的低字与符号无关。MULHSU 仅对 rs1 作符号扩展。
    reg signed [32:0] mul_a, mul_b;
    reg mul_high;
    always @(posedge clk) begin
        if (!rst_n) begin
            mul_valid <= 1'b0;
        end else begin
            mul_valid <= issue_mul;
            if (issue_mul) begin
                mul_a <= {(md_op != `MD_MULHU) && src_a[31], src_a};
                mul_b <= {((md_op == `MD_MUL) || (md_op == `MD_MULH)) && src_b[31], src_b};
                mul_high <= (md_op != `MD_MUL);
            end
        end
    end

    // MEM/WB 是乘法流水线的输出寄存器。无效周期的数据由 mul_valid 屏蔽。
    wire signed [65:0] product = mul_a * mul_b;
    assign mul_result = mul_high ? product[63:32] : product[31:0];

    // 除法单独锁存输入，前一条乘积可在启动除法时正常进入 WB。
    reg [2:0]  op_q;         // 锁存的运算类型
    reg [31:0] a_q, b_q;     // 锁存的操作数
    reg [31:0] quo;          // 除法：商移位寄存器（初值为 |被除数|）
    reg [31:0] div;          // 除法：|除数|
    reg [32:0] rem;          // 除法：余数（33 位，含移位进位）
    reg [5:0]  cnt;          // 除法迭代计数 0..31

    wire is_signed_in = (md_op == `MD_DIV) || (md_op == `MD_REM);

    // 有符号除法的幅值（注意 32'h8000_0000 取负仍为自身，属正常补码行为）。
    wire [31:0] src_a_mag = src_a[31] ? (~src_a + 32'd1) : src_a;
    wire [31:0] src_b_mag = src_b[31] ? (~src_b + 32'd1) : src_b;

    // 一周期的恢复余数迭代：余数左移并入被除数最高位，够减则置商位。
    wire [32:0] rem_shift = {rem[31:0], quo[31]};
    wire [31:0] quo_shift = {quo[30:0], 1'b0};
    wire        ge        = (rem_shift >= {1'b0, div});
    wire [32:0] rem_nxt   = ge ? (rem_shift - {1'b0, div}) : rem_shift;
    wire [31:0] quo_nxt   = ge ? (quo_shift | 32'd1) : quo_shift;

    // 除法收尾：按 RISC-V 规范处理除零、有符号溢出与符号修正。
    function [31:0] finish_div;
        input [2:0]  op;
        input [31:0] a;
        input [31:0] b;
        input [31:0] q;   // 幅值商
        input [31:0] r;   // 幅值余数
        begin
            case (op)
                `MD_DIV: begin
                    if (b == 32'd0)
                        finish_div = 32'hFFFF_FFFF;                       // 除零：商 = -1
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        finish_div = 32'h8000_0000;                       // 溢出：-2^31 / -1
                    else
                        finish_div = (a[31] ^ b[31]) ? (~q + 32'd1) : q;  // 向零截断
                end
                `MD_REM: begin
                    if (b == 32'd0)
                        finish_div = a;                                   // 除零：余数 = 被除数
                    else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)
                        finish_div = 32'd0;                               // 溢出：余数 = 0
                    else
                        finish_div = a[31] ? (~r + 32'd1) : r;            // 余数符号随被除数
                end
                `MD_DIVU: finish_div = (b == 32'd0) ? 32'hFFFF_FFFF : q;  // 无符号除零：-1
                `MD_REMU: finish_div = (b == 32'd0) ? a : r;              // 无符号除零：被除数
                default:  finish_div = 32'd0;
            endcase
        end
    endfunction

    assign div_busy = (state == S_DIV);
    assign div_done = (state == S_DONE);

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
            div_result <= 32'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (issue_div) begin
                        op_q <= md_op;
                        a_q  <= src_a;
                        b_q  <= src_b;
                        cnt  <= 6'd0;
                        rem  <= 33'd0;
                        quo <= is_signed_in ? src_a_mag : src_a;
                        div <= is_signed_in ? src_b_mag : src_b;
                        state <= S_DIV;
                    end
                end
                S_DIV: begin
                    rem <= rem_nxt;
                    quo <= quo_nxt;
                    if (cnt == 6'd31) begin
                        div_result <= finish_div(op_q, a_q, b_q, quo_nxt, rem_nxt[31:0]);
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
