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
    output wire [31:0] div_result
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

    // DIV/REM 先取幅值。32 位补码的最小负数取反加一仍为 0x80000000。
    wire signed_op = (md_op == `MD_DIV) || (md_op == `MD_REM);
    wire neg_a = signed_op && src_a[31];
    wire neg_b = signed_op && src_b[31];
    wire [31:0] num = neg_a ? -src_a : src_a;
    wire [31:0] den = neg_b ? -src_b : src_b;
    wire want_rem = (md_op == `MD_REM) || (md_op == `MD_REMU);

    reg [31:0] quo;          // 左端移出被除数，右端移入已确定的商
    reg [31:0] rem;          // 每次迭代后 0 <= rem < D
    reg [31:0] divisor;
    reg [33:0] triple;       // 启动时锁存 3D，避免在迭代路径上串接加法器
    reg [3:0]  steps_left;   // 剩余迭代次数减一，0 表示最后一拍
    reg rem_q, negate_q;

    // Radix-4：T = 4*rem + 下一对输入位，故 T < 4D。三路并行试减，
    // 第 35 位是借位。选最大可减倍数后，余数仍小于 D，只需保存 32 位。
    wire [33:0] trial = {rem, quo[31:30]};
    wire [34:0] sub1 = {1'b0, trial} - {3'b0, divisor};
    wire [34:0] sub2 = {1'b0, trial} - {2'b0, divisor, 1'b0};
    wire [34:0] sub3 = {1'b0, trial} - {1'b0, triple};
    wire [1:0] digit = !sub3[34] ? 2'd3 :
                       !sub2[34] ? 2'd2 :
                       !sub1[34] ? 2'd1 : 2'd0;
    wire [31:0] rem_next = !sub3[34] ? sub3[31:0] :
                           !sub2[34] ? sub2[31:0] :
                           !sub1[34] ? sub1[31:0] : trial[31:0];

    // 只在完成拍消费结果。符号修正放在迭代寄存器之后，余数符号随被除数。
    wire [31:0] magnitude = rem_q ? rem : quo;
    assign div_result = negate_q ? -magnitude : magnitude;
    assign div_busy = (state == S_DIV);
    assign div_done = (state == S_DONE);

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= S_IDLE;
            quo <= 32'd0;
            rem <= 32'd0;
            divisor <= 32'd0;
            triple <= 34'd0;
            steps_left <= 4'd0;
            rem_q <= 1'b0;
            negate_q <= 1'b0;
        end else begin
            case (state)
                S_IDLE: if (issue_div) begin
                    rem_q <= want_rem;
                    negate_q <= want_rem ? neg_a : (neg_a ^ neg_b);
                    if (den == 0) begin
                        // 除零直接使用原始位型，不再修正符号。
                        quo <= 32'hffff_ffff;
                        rem <= src_a;
                        negate_q <= 1'b0;
                        state <= S_DONE;
                    end else if (den == 1) begin
                        // 含 -2^31 / -1。商按 32 位回绕，余数为零。
                        quo <= num;
                        rem <= 32'd0;
                        state <= S_DONE;
                    end else if (num < den) begin
                        quo <= 32'd0;
                        rem <= num;
                        state <= S_DONE;
                    end else begin
                        divisor <= den;
                        triple <= {2'b0, den} + {1'b0, den, 1'b0};
                        rem <= 32'd0;
                        // 跳过幅值的前导零字节，每跳过一字节少迭代 4 拍。
                        if (num[31:8] == 0) begin
                            quo <= {num[7:0], 24'd0};
                            steps_left <= 4'd3;
                        end else if (num[31:16] == 0) begin
                            quo <= {num[15:0], 16'd0};
                            steps_left <= 4'd7;
                        end else if (num[31:24] == 0) begin
                            quo <= {num[23:0], 8'd0};
                            steps_left <= 4'd11;
                        end else begin
                            quo <= num;
                            steps_left <= 4'd15;
                        end
                        state <= S_DIV;
                    end
                end
                S_DIV: begin
                    quo <= {quo[29:0], digit};
                    rem <= rem_next;
                    if (steps_left == 0)
                        state <= S_DONE;
                    else
                        steps_left <= steps_left - 4'd1;
                end
                S_DONE: state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
