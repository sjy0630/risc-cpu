// csr_file.v - 教学级 Minimal M-Mode CSR 与特权状态（Zicsr 子集）。
// Source: docs/Interface.md (v2.3) §4.5. Owner: B.
// 支持 mstatus / mtvec / mepc / mcause / mhartid（只读 0）以及
// mcycle/mcycleh、minstret/minstreth 计数器；未实现地址或写只读 CSR 触发 STOP_CSR。
// 防组合环：csr_access_err 只由 ex_valid 门控，绝不依赖 ex_fire。
`default_nettype none
`include "riscv_defines.vh"

module csr_file (
    input  wire        clk,            // 全局时钟
    input  wire        rst_n,          // 同步低有效复位
    input  wire        ex_valid,       // EX 阶段指令有效标志（纯组合错误判定用）
    input  wire        ex_fire,        // 本拍 CSR/ecall/mret 被接受执行（门控全部状态写入）
    input  wire [11:0] csr_addr,       // CSR 访问地址
    input  wire [1:0]  csr_op,         // CSR 操作类型 (CSR_NOP / RW / RS / RC)
    input  wire        csr_re_mask,    // CSRRW(I) 且 rd=x0 时为 0；其余 CSR 指令为 1
    input  wire        csr_we_mask,    // 实际写使能（RW 为 1；RS/RC 仅当 rs1/uimm != 0 时为 1）
    input  wire [31:0] csr_wdata,      // CSR 写入操作数（rs1_fwd 或 5 位零扩展立即数）
    output wire [31:0] csr_rdata,      // 读出的 CSR 旧值（读掩码为 0 或非法地址返回 0）
    output wire        csr_access_err, // 访问未实现 CSR 或写只读 CSR（纯组合）
    input  wire        is_ecall,       // EX 阶段触发 ecall
    input  wire        is_mret,        // EX 阶段执行 mret
    input  wire [31:0] ex_pc,          // 当前 ecall 指令的 PC
    input  wire        wb_inst_retire, // WB 阶段正常指令退休（minstret + 1）
    input  wire        halt,           // 已停机，冻结 mcycle 与 minstret
    output wire [31:0] mtvec_out,      // 直连 branch_resolve，供 ecall 跳转
    output wire [31:0] mepc_out        // 直连 branch_resolve，供 mret 返回
);

    // ---- CSR 地址映射（M0 冻结清单） ----
    localparam [11:0] CSR_MSTATUS   = 12'h300;
    localparam [11:0] CSR_MTVEC     = 12'h305;
    localparam [11:0] CSR_MEPC      = 12'h341;
    localparam [11:0] CSR_MCAUSE    = 12'h342;
    localparam [11:0] CSR_MHARTID   = 12'hF14;
    localparam [11:0] CSR_MCYCLE    = 12'hB00;
    localparam [11:0] CSR_MINSTRET  = 12'hB02;
    localparam [11:0] CSR_MCYCLEH   = 12'hB80;
    localparam [11:0] CSR_MINSTRETH = 12'hB82;

    // mstatus：仅实现 MIE[3] / MPIE[7] / MPP[12:11]（固定 M = 2'b11）。
    localparam [31:0] MSTATUS_RESET = 32'h0000_1800;

    reg [31:0] mstatus;
    reg [31:0] mtvec;
    reg [31:0] mepc;
    reg [31:0] mcause;
    reg [63:0] mcycle;
    reg [63:0] minstret;

    wire csr_inst   = (csr_op != `CSR_NOP);
    wire is_mhartid = (csr_addr == CSR_MHARTID);

    wire addr_impl = (csr_addr == CSR_MSTATUS)  || (csr_addr == CSR_MTVEC)     ||
                     (csr_addr == CSR_MEPC)     || (csr_addr == CSR_MCAUSE)    ||
                     (csr_addr == CSR_MHARTID)  || (csr_addr == CSR_MCYCLE)    ||
                     (csr_addr == CSR_MINSTRET) || (csr_addr == CSR_MCYCLEH)   ||
                     (csr_addr == CSR_MINSTRETH);

    // 实际写 CSR：必须是 CSR 指令、写掩码有效、地址已实现且非只读。
    wire csr_write = ex_fire && csr_inst && csr_we_mask && addr_impl && !is_mhartid;

    // ---- 读端口：返回旧值；读屏蔽或非法地址返回 0 ----
    reg [31:0] csr_old;
    always @* begin
        case (csr_addr)
            CSR_MSTATUS:   csr_old = mstatus;
            CSR_MTVEC:     csr_old = mtvec;
            CSR_MEPC:      csr_old = mepc;
            CSR_MCAUSE:    csr_old = mcause;
            CSR_MHARTID:   csr_old = 32'd0;
            CSR_MCYCLE:    csr_old = mcycle[31:0];
            CSR_MINSTRET:  csr_old = minstret[31:0];
            CSR_MCYCLEH:   csr_old = mcycle[63:32];
            CSR_MINSTRETH: csr_old = minstret[63:32];
            default:       csr_old = 32'd0;
        endcase
    end

    assign csr_rdata = (csr_inst && csr_re_mask && addr_impl) ? csr_old : 32'd0;

    // 纯组合非法判定：只受 ex_valid 门控。
    assign csr_access_err = ex_valid && csr_inst &&
                            (!addr_impl || (csr_we_mask && is_mhartid));

    // ---- 写数据：RW 直接写，RS 置位，RC 清零 ----
    reg [31:0] csr_new;
    always @* begin
        case (csr_op)
            `CSR_RW: csr_new = csr_wdata;
            `CSR_RS: csr_new = csr_old |  csr_wdata;
            `CSR_RC: csr_new = csr_old & ~csr_wdata;
            default: csr_new = csr_old;
        endcase
    end

    // ---- 计数器：软件写入优先，运行周期自增，halt 冻结 ----
    wire run = !halt;

    wire wr_mcycle    = csr_write && (csr_addr == CSR_MCYCLE);
    wire wr_mcycleh   = csr_write && (csr_addr == CSR_MCYCLEH);
    wire wr_minstret  = csr_write && (csr_addr == CSR_MINSTRET);
    wire wr_minstreth = csr_write && (csr_addr == CSR_MINSTRETH);

    wire [31:0] mcycle_l_inc  = mcycle[31:0] + 32'd1;
    wire        mcycle_carry  = (mcycle[31:0] == 32'hFFFF_FFFF);
    wire [31:0] mcycle_l_nxt  = wr_mcycle  ? csr_new :
                                (run ? mcycle_l_inc : mcycle[31:0]);
    wire [31:0] mcycle_h_nxt  = wr_mcycleh ? csr_new :
                                (run ? (mcycle[63:32] + {31'd0, mcycle_carry && !wr_mcycle})
                                     : mcycle[63:32]);

    wire retire = wb_inst_retire && run;
    wire [31:0] minstret_l_inc = minstret[31:0] + 32'd1;
    wire        minstret_carry = (minstret[31:0] == 32'hFFFF_FFFF);
    wire [31:0] minstret_l_nxt = wr_minstret ? csr_new :
                                 (retire ? minstret_l_inc : minstret[31:0]);
    wire [31:0] minstret_h_nxt = wr_minstreth ? csr_new :
                                 (retire ? (minstret[63:32] + {31'd0, minstret_carry && !wr_minstret})
                                         : minstret[63:32]);

    // ---- 特权状态更新（ecall/mret 与 CSR 写在本拍互斥） ----
    reg [31:0] mstatus_nxt;
    always @* begin
        mstatus_nxt = mstatus;
        if (csr_write && (csr_addr == CSR_MSTATUS))
            mstatus_nxt = {19'd0, 2'b11, 3'd0, csr_new[7], 3'd0, csr_new[3], 3'd0};
        else if (ex_fire && is_ecall) begin
            mstatus_nxt[7] = mstatus[3];   // MPIE <= MIE
            mstatus_nxt[3] = 1'b0;         // MIE  <= 0
        end else if (ex_fire && is_mret) begin
            mstatus_nxt[3] = mstatus[7];   // MIE  <= MPIE
            mstatus_nxt[7] = 1'b1;         // MPIE <= 1
        end
    end

    wire [31:0] mtvec_nxt = (csr_write && (csr_addr == CSR_MTVEC))
                            ? {csr_new[31:2], 2'b00} : mtvec;   // Direct 模式、BASE 4 字节对齐
    wire [31:0] mepc_nxt  = (ex_fire && is_ecall)
                            ? {ex_pc[31:2], 2'b00} :
                            (csr_write && (csr_addr == CSR_MEPC))
                            ? {csr_new[31:2], 2'b00} : mepc;    // 低两位恒 0
    wire [31:0] mcause_nxt = (ex_fire && is_ecall) ? 32'd11 :
                             (csr_write && (csr_addr == CSR_MCAUSE)) ? csr_new : mcause;

    always @(posedge clk) begin
        if (!rst_n) begin
            mstatus  <= MSTATUS_RESET;
            mtvec    <= 32'd0;
            mepc     <= 32'd0;
            mcause   <= 32'd0;
            mcycle   <= 64'd0;
            minstret <= 64'd0;
        end else begin
            mstatus       <= mstatus_nxt;
            mtvec         <= mtvec_nxt;
            mepc          <= mepc_nxt;
            mcause        <= mcause_nxt;
            mcycle[31:0]  <= mcycle_l_nxt;
            mcycle[63:32] <= mcycle_h_nxt;
            minstret[31:0]  <= minstret_l_nxt;
            minstret[63:32] <= minstret_h_nxt;
        end
    end

    assign mtvec_out = mtvec;
    assign mepc_out  = mepc;

endmodule

`default_nettype wire
