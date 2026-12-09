// debounce.v - async input synchronizer + debounce filter (single bit).
// Source: docs/Interface.md (v2.3) §6.3.
// Owner: C.
//
// 输入 din 视为板级异步引脚：内部先做两级同步，再要求电平连续稳定
// CNT_MAX 个时钟周期才更新 dout，从而滤除机械抖动。
// CNT_MAX 必须小于 2^CNT_W；100 MHz 下 1_000_000 约等于 10 ms。
`default_nettype none

module debounce #(
    parameter integer CNT_W   = 20,
    parameter integer CNT_MAX = 1_000_000
) (
    input  wire clk,
    input  wire rst_n,
    input  wire din,        // 异步原始输入
    output reg  dout        // 消抖后的稳定电平
);

    reg din_meta;
    reg din_sync;

    // 两级同步：降低亚稳态传播概率
    always @(posedge clk) begin
        if (!rst_n) begin
            din_meta <= 1'b0;
            din_sync <= 1'b0;
        end else begin
            din_meta <= din;
            din_sync <= din_meta;
        end
    end

    // 连续稳定 CNT_MAX 拍才翻转
    reg [CNT_W-1:0] cnt;

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt  <= {CNT_W{1'b0}};
            dout <= 1'b0;
        end else if (din_sync != dout) begin
            if (cnt == CNT_MAX - 1) begin
                dout <= din_sync;                 // 稳定够久，更新输出
                cnt  <= {CNT_W{1'b0}};
            end else begin
                cnt  <= cnt + 1'b1;
            end
        end else begin
            cnt <= {CNT_W{1'b0}};                 // 输入已稳定，计数复位
        end
    end

endmodule

`default_nettype wire