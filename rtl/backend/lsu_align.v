// lsu_align.v - 访存对齐检查（EX）与字节对齐/扩展（MEM）两个纯组合子模块。
// Source: docs/Interface.md (v2.3) §4.4. Owner: B.
// 顶层负责在停机/无效时对 dmem_re / dmem_we 做最终门控，本文件只描述数据通路。
`default_nettype none
`include "riscv_defines.vh"

// EX 阶段：自然对齐检查（组合逻辑，结果用于阻断非法访存并触发停机）。
module lsu_addr_check (
    input  wire [1:0] addr_low2,      // 访存地址最低 2 位 (addr[1:0])
    input  wire       mem_read,       // 读使能
    input  wire       mem_write,      // 写使能
    input  wire [2:0] mem_width,      // 访存宽度控制 (funct3)
    output wire       misaligned_err  // 半字访问 addr[0]!=0 或字访问 addr[1:0]!=0
);

    wire access = mem_read | mem_write;

    // funct3[1:0]：00 = 字节，01 = 半字，10 = 字，11 为保留编码（译码器已判非法）。
    reg width_err;
    always @* begin
        case (mem_width[1:0])
            2'b00:   width_err = 1'b0;                    // LB/SB/LBU：无对齐要求
            2'b01:   width_err = addr_low2[0];            // LH/SH/LHU：2 字节对齐
            2'b10:   width_err = (addr_low2 != 2'b00);    // LW/SW：4 字节对齐
            default: width_err = 1'b1;                    // 保留宽度
        endcase
    end

    assign misaligned_err = access && width_err;

endmodule

// MEM 阶段：Store 字节写掩码/数据移位对齐 & Load 数据截取扩展（组合逻辑）。
module lsu_align (
    input  wire [1:0]  addr_low2,     // 访存地址最低 2 位 (addr[1:0])
    input  wire        mem_write,     // 写使能
    input  wire [2:0]  mem_width,     // 访存宽度与符号扩展控制 (funct3)
    input  wire [31:0] store_data_in, // 前递后的 Store 写数据 (rs2)
    output wire [3:0]  dmem_we,       // 字节写掩码（非 Store 时为 0，顶层再行门控）
    output wire [31:0] dmem_wdata,    // 按字节位置移位对齐后的 32 位写数据
    input  wire [31:0] dmem_rdata,    // 从 DMEM 读回的 32 位原始整字
    output wire [31:0] load_data_out  // 截取并完成符号/零扩展后的 32 位 Load 结果
);

    // 字节偏移：0/8/16/24 位。SB 与 SH 都通过左移落到目标 byte lane。
    wire [4:0] shamt = {addr_low2, 3'b000};

    reg [3:0]  we_r;
    reg [31:0] wdata_r;

    // Store：按访存宽度生成写掩码并把数据移动到对应字节车道。
    always @* begin
        we_r    = 4'b0000;
        wdata_r = 32'd0;
        if (mem_write) begin
            case (mem_width[1:0])
                2'b00: begin                                   // SB
                    we_r    = 4'b0001 << addr_low2;
                    wdata_r = store_data_in << shamt;
                end
                2'b01: begin                                   // SH
                    we_r    = 4'b0011 << addr_low2;
                    wdata_r = store_data_in << shamt;
                end
                2'b10: begin                                   // SW
                    we_r    = 4'b1111;
                    wdata_r = store_data_in;
                end
                default: begin                                 // 保留宽度：不写
                    we_r    = 4'b0000;
                    wdata_r = 32'd0;
                end
            endcase
        end
    end

    wire [7:0]  byte_lane = dmem_rdata >> shamt;   // 取目标字节
    wire [15:0] half_lane = dmem_rdata >> shamt;   // 取目标半字

    // Load：funct3 区分宽度与符号扩展；非法宽度输出 0（不会写回）。
    reg [31:0] load_r;
    always @* begin
        case (mem_width)
            3'b000:  load_r = {{24{byte_lane[7]}},  byte_lane};   // LB
            3'b001:  load_r = {{16{half_lane[15]}}, half_lane};   // LH
            3'b010:  load_r = dmem_rdata;                         // LW
            3'b100:  load_r = {24'd0, byte_lane};                 // LBU
            3'b101:  load_r = {16'd0, half_lane};                 // LHU
            default: load_r = 32'd0;
        endcase
    end

    assign dmem_we       = we_r;
    assign dmem_wdata    = wdata_r;
    assign load_data_out = load_r;

endmodule

`default_nettype wire
