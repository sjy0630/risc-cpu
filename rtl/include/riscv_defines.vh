`ifndef RISCV_DEFINES_VH
`define RISCV_DEFINES_VH
// 1. 立即数类型编码 (imm_type [2:0])
`define IMM_I      3'd0   // I-type (ADDI, LW, JALR)
`define IMM_S      3'd1   // S-type (SW, SH, SB)
`define IMM_B      3'd2   // B-type (BEQ, BNE, BLT...)
`define IMM_U      3'd3   // U-type (LUI, AUIPC)
`define IMM_J      3'd4   // J-type (JAL)
`define IMM_Z      3'd5   // CSR 5-bit 无符号立即数零扩展 (inst[19:15])

// 2. ALU 运算类型 (alu_op [3:0])
`define ALU_ADD    4'd0
`define ALU_SUB    4'd1
`define ALU_SLL    4'd2
`define ALU_SLT    4'd3
`define ALU_SLTU   4'd4
`define ALU_XOR    4'd5
`define ALU_SRL    4'd6
`define ALU_SRA    4'd7
`define ALU_OR     4'd8
`define ALU_AND    4'd9
`define ALU_COPYB  4'd10  // 用于 LUI 指令直接透传立即数 B

// 3. M 扩展乘除法操作类型 (md_op [2:0])
`define MD_MUL     3'd0
`define MD_MULH    3'd1
`define MD_MULHSU  3'd2
`define MD_MULHU   3'd3
`define MD_DIV     3'd4
`define MD_DIVU    3'd5
`define MD_REM     3'd6
`define MD_REMU    3'd7

// 4. CSR 操作类型 (csr_op [1:0])
`define CSR_NOP    2'd0
`define CSR_RW     2'd1   // csrrw / csrrwi
`define CSR_RS     2'd2   // csrrs / csrrsi
`define CSR_RC     2'd3   // csrrc / csrrci

// 5. 写回数据源选择 (wb_sel [1:0])
`define WB_ALU     2'd0   // 来自 ALU 或 M 扩展结果
`define WB_MEM     2'd1   // 来自 DMEM 读出对齐扩展后的数据
`define WB_PC4     2'd2   // 来自 PC + 4 (jal / jalr)
`define WB_CSR     2'd3   // 来自 CSR 读出旧值

// 6. 前递源选择 (fwd_sel [1:0])
`define FWD_NONE   2'd0   // 无前递，使用寄存器堆读出值
`define FWD_EXMEM  2'd1   // 来自 MEM 阶段前递总线 (mem_forward_data)
`define FWD_MEMWB  2'd2   // 来自 WB 阶段写回总线 (wb_write_data)

// 7. 默认气泡指令 (NOP = addi x0, x0, 0)
`define INST_NOP   32'h0000_0013

// 8. 教学停机标记（stop_reason [2:0]）
`define STOP_NONE     3'd0
`define STOP_EBREAK   3'd1
`define STOP_ILLEGAL  3'd2
`define STOP_LALIGN   3'd3
`define STOP_SALIGN   3'd4
`define STOP_IALIGN   3'd5
`define STOP_CSR      3'd6
`endif
