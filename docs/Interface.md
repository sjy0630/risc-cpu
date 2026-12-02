# Interface — RTL 接口与时序契约

> v2.2 课程交付审阅稿 | 基于原《CPU 分工与接口规格书 v2.0》。本文件是端口、编码与跨模块时序的唯一规范来源；修订方案须经 A/B/C 在 M0 确认，尤其是 BRAM 包装器实测时序。尚未编写或验证 RTL。

## 1. 全局约定

- 单时钟 `clk`，上升沿同步设计；`rst_n` 同步低有效。所有外部状态写入也需受 `rst_n` 门控。
- `if_ / id_ / ex_ / mem_ / wb_` 表示各流水级；`if_id_ / id_ex_ / ex_mem_ / mem_wb_` 表示段间寄存器字段。控制高有效，选择器用 `_sel` 后缀。
- 寄存器堆双组合读、单同步写；`x0` 读零、写忽略，WB 同拍读写旁路始终保留（即使关闭流水线前递）。
- 所有有效位由段间寄存器或取指单元维护，气泡 `valid=0`；真实 NOP `valid=1`。
- 下列公共头文件编码沿用 v2.0，新增停机类型。C 维护 `riscv_defines.vh`，全员共同评审修改。

```verilog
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
```

### 1.1 公共配置参数

| 参数 | 值 | 规则 |
|---|---|---|
| `ENABLE_FORWARDING` | 1（交付）；0（仅可选实验） | P0/P1 固定 1；仅当实现并验证完整 RAW stall 后才支持 0，非必做 |
| `BPU_MODE` | 0 / 2，P0 默认 0，P1 目标 2；1 可选 | 0=静态不跳转，2=BTB+2-bit；1-bit BHT 非必做 |
| `ENABLE_M` | 0 / 1，默认 0 | 禁用时 M 编码非法 |
| `ENABLE_CSR` | 0 / 1，默认 0 | 禁用时 CSR/ECALL/MRET 未实现；EBREAK 教学停机保留 |
| `RESET_PC` | 32 位，默认 0 | pc_bpu 与 SoC 镜像基址一致 |

所有参数均为 elaboration / 编译或综合期常量，不是运行时输入端口；不同配置独立仿真、综合与记录。最终 bitstream 固定选用已验证的配置，不增加板级切换按键、拨码开关或多套预测器选择电路。P0 必须支持完整前递及 BPU_MODE=0；P1 增加 BPU_MODE=2；BPU_MODE=1 与 ENABLE_FORWARDING=0 只有在实施可选实验时才需要支持，未实现组合应明确拒绝而非静默运行。译码器与顶层共享扩展开关，测试/性能脚本须记录实际配置。

## 2. 流水线控制、握手与副作用

### 2.1 核心事件与优先级

- `ex_md_wait = ex_valid && ex_is_md && !md_done`；`ex_fire = rst_n && ex_valid && !ex_md_wait && !stop_pending`。`ex_fire` 是本拍 EX 可以完成的事件，不是单独的有效位。对普通分支与 CSR，还必须排除 EX 故障/停机标记；故障判定不得反过来依赖被故障门控的 fire，避免组合环。
- `ex_stop` 表示 `ex_fire` 且存在 EBREAK 或故障；EX 检测有效后立刻冲刷年轻指令并锁存 `stop_pending`，停止取指，标记自身继续进入 MEM/WB。正常分支重定向/CSR 副作用被屏蔽。
- `ex_ecall_event = ex_fire && ex_is_ecall && !ex_stop`；产生异常跳转和 CSR 更新，EX/MEM 插入无效气泡；输出独立 trap 事件，不增加 `minstret`。
- `wb_inst_retire = rst_n && wb_valid && (wb_stop_reason == STOP_NONE) && !halt`；普通 WB 写 GPR 还需 `wb_reg_write && wb_rd != 0`。停机标记在 WB 设置 sticky `halt`，保留原因和 PC，不退休。复位清除停机状态。
- 顺序优先级：复位 > 已停机/EX 停机事件 > 有效 EX 重定向 > EX M 等待 > ID 系统串行化 > 结构/数据冒险 > 正常。停止取指不能阻止较老指令完成。`flush` 对单个寄存器优先于 `stall`。

| 条件（从上至下优先匹配） | PC/IMEM | IF/ID | ID/EX | EX/MEM | MEM/WB |
|---|---|---|---|---|---|
| 复位 | PC=RESET_PC，无读请求 | 清空 | 清空 | 清空 | 清空 |
| halt / stop_pending（无新 stop） | 保持、禁止读 | 清空 | 清空 | 清空 | 已有 MEM 继续流入，halt 后无效 |
| EX 产生 stop | 保持、禁止读 | 清空 | 清空 | 锁存 stop 标记 | 更新 |
| EX 重定向（普通分支/MRET） | 目标地址发读请求 | 清空 | 清空 | 更新 | 更新 |
| ECALL | 目标地址发读请求 | 清空 | 清空 | 清空 | 更新 |
| EX M 等待 | 保持、禁止读 | 保持 | 保持 | 清空 | 更新 |
| ID 系统指令等待较老指令排空 | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| 系统指令在 EX/MEM/WB | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| Load-Use / 无前递 RAW / 单端口冲突 | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| 正常（包括 M done 且无其他冒险） | 正常取指 | 更新 | 更新 | 更新 | 更新 |

表中“更新”指锁存上一级有效字段；M done 仅解除 EX 等待，不覆盖同拍其他冒险。`flush_mem` 是插入气泡，不是撤销较老 MEM 指令的当前访存；停机标记要优先于普通 EX/MEM 清空逻辑。系统指令在 EX/MEM/WB 的判定需与各阶段 valid 同时为 1。

### 2.2 数据相关与结构冒险

有前递时：`EX Load` 的非零 rd 与 ID 真正使用的 rs1/rs2 相等则停顿一拍。Store 的 rs2 仅作为写数据且 rs1 不冲突时，允许免停顿（依赖 WB→MEM 前递）。例如 `lw x5,0(x1); sw x5,0(x2)` 不停顿；`lw x5,0(x1); sw x2,0(x5)` 必须停顿。

无前递可选实验（非交付要求）：对 ID 真正使用的每个非零源寄存器，若与有效 EX/MEM 中任一写 GPR 的 rd 匹配，冻结 ID 并插入气泡；WB 同拍旁路仍有效，故无需等待 WB 离开。不能沿用 Store rs2 的免停顿例外。

单端口结构冒险：`id_valid && id_mem_read && ex_valid && ex_mem_write` 时在 ID 插入一个气泡，使下一条 Load 不会与较老 Store 在同周期占用 DMEM。该规则始终启用，包括可选无前递实验。

EX 前递先检查最新的 MEM 写者；匹配但数据未就绪时绝不回退到同 rd 的旧 WB 值。正常 EX 消费者由 Load-Use 规则保证不会遇到该情况；Store 仅写数据依赖 Load 是特例，由下一拍 WB→MEM 纠正。MEM→EX 优先于 WB→EX；x0 永远为零。Store 地址和 Store 数据分别处理。

### 2.3 M 握手

`start` 在 idle 且当前有效 M 指令未完成时置 1，在上升沿锁存前递后的 A/B、md_op；`busy` 为运算进行中；`done` 与有效 result 同时保持一个完整周期，此周期 busy=0。顶层 `ex_md_wait` 在 start 前已为 1；完成周期不重复 start，EX/MEM 在结束边沿接受 result。随后允许下一条 M 指令启动。仅 M 等待会保持 ID/EX，其他冒险均不保持正在完成的 EX。复位取消运算。乘法也统一握手，具体延迟由 B 实现并记录，不将固定拍数当作接口条件。

### 2.4 CSR / 异常 / 停机

ID 中的 CSR/ECALL/MRET 等待 EX、MEM、WB 均无有效指令后进入 EX；系统指令在 EX/MEM/WB 期间暂停年轻指令进入 EX。ECALL/MRET 的重定向优先于普通串行化。CSR 在 EX fire 时读取旧值、更新一次；CSR 旧值经 EX/MEM 传至 WB。CSR 写掩码按源字段而非运行时数值决定，CSRRW(I) 即使操作数为 0 仍写；CSRRW(I) rd=x0 不读。

- 建议最小 CSR 清单（M0 确认）：`mstatus` 0x300（MIE/MPIE，MPP 固定 M）、`mtvec` 0x305（Direct，仅支持对齐 BASE）、`mepc` 0x341（低两位 0）、`mcause` 0x342、`mhartid` 0xF14（只读 0）、`mcycle/minstret` 0xB00/0xB02 与高半部 0xB80/0xB82。未列出的 CSR 或写只读 CSR 进入 STOP_CSR，不假装实现。
- ECALL：mepc=当前 PC，mcause=11，MPIE←MIE，MIE←0，跳 mtvec BASE；MRET：MIE←MPIE，MPIE←1，跳 mepc。无中断/其他特权级。
- mcycle 64 位每个运行周期加 1；minstret 64 位仅 wb_inst_retire 加 1；软件写对应计数器时该计数器写入优先。停机后冻结性能计数器，TB 采用相同边界。CSR 读旧值取 EX 结算边沿前的值。
- EBREAK 是课程测试约定的停机标记，不是完整架构 breakpoint trap；非法指令、非对齐访存、非对齐实际控制流目标与非法 CSR 采用故障停机。非对齐跳转只在实际跳转时检测，IALIGN=32；JALR 清 bit0 后仍需检查 bit1。故障指令不得写 GPR/CSR/DMEM 或更新 BPU；更年轻指令禁止产生任何副作用。
- `debug_trap_valid` 只报告 ECALL，不是 `debug_wb_valid`。完整参考模型适配需处理异常及 EBREAK 环境差异，不能把停机标记伪装成退休。

## 3. 成员 A：模块端口

### 1. 取指与动态分支预测单元（`pc_bpu.v`）
> 参数 `RESET_PC` 默认 0；综合期 `BPU_MODE`：0=静态不跳转（P0 默认），2=BTB+2-bit BHT（P1 目标），1=BTB+1-bit BHT（仅可选实验）。无运行时切换端口。
> 采用地址线前移（`pc_next` 直连 `IMEM`）适配同步读 BRAM，内置 `BTB + 2-bit BHT` 动态分支预测器。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 全局复位（复位后 `pc` 初始化为 `RESET_PC`（默认 `32'h0000_0000`）） |
| `input` | `stall_if` | 1 | 冻结 `PC` 寄存器更新 |
| `input` | `stop_fetch` | 1 | 停机标记已产生或已停机；禁止发出新取指请求 |
| `input` | `ex_redirect_en` | 1 | `EX` 阶段确认需要控制流重定向（分支预测失败、`jalr` 预测失误、`ecall`、`mret`） |
| `input` | `ex_redirect_pc` | 32 | `EX` 阶段送回的正确重定向目标地址（优先级最高） |
| `input` | `ex_bpu_update_en` | 1 | `EX` 阶段有效分支/跳转指令结算完毕，使能更新 BTB 和 BHT |
| `input` | `ex_pc` | 32 | `EX` 阶段分支指令自身的 `PC`（用于索引更新 BTB/BHT） |
| `input` | `ex_actual_taken` | 1 | `EX` 阶段分支指令的真实跳转方向 |
| `input` | `ex_actual_target` | 32 | `EX` 阶段算出的真实跳转目标地址 |
| `output` | `pc` | 32 | 当前正在取指的 `PC` 值 |
| `output` | `pc_plus4` | 32 | 当前 `PC + 4` |
| `output` | `pc_next` | 32 | 下一拍即将锁存的 `PC`（直接送入 `IMEM` 地址端） |
| `output` | `imem_en` | 1 | 本拍是否实际发出取指请求；包含首拍填充、重定向和停机优先级 |
| `output` | `if_valid` | 1 | 当前 `pc` 与 `imem_rdata` 对应且有效；首拍请求后置 1 |
| `output` | `if_pred_next_pc` | 32 | 预测的下一条指令地址（命中且预测跳时为 `BTB_target`，否则为 `pc_plus4`） |

### 2. 指令译码器（`decoder.v`）
> 参数 `ENABLE_M`、`ENABLE_CSR` 由顶层统一传入。
> 纯组合逻辑译码器。显式输出 `uses_rs1` / `uses_rs2` 以避免 I 型立即数误触发 Load-Use 停顿；未识别指令输出 `illegal_inst` 防止产生写副作用。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `inst` | 32 | 来自 `IF/ID` 寄存器的 32 位指令机器码 |
| `output` | `rs1` | 5 | 源寄存器 1 编号 (`inst[19:15]`) |
| `output` | `rs2` | 5 | 源寄存器 2 编号 (`inst[24:20]`) |
| `output` | `rd` | 5 | 目标寄存器编号 (`inst[11:7]`) |
| `output` | `uses_rs1` | 1 | `1` = 当前指令真正读取 `rs1`（用于精确冒险检测与前递） |
| `output` | `uses_rs2` | 1 | `1` = 当前指令真正读取 `rs2`（I 型/Load/JALR/U/J 型为 `0`） |
| `output` | `csr_addr` | 12 | CSR 寄存器地址 (`inst[31:20]`) |
| `output` | `imm_type` | 3 | 立即数类型编码 (`IMM_I ~ IMM_Z`) |
| `output` | `alu_op` | 4 | ALU 运算操作码 |
| `output` | `alu_src_a` | 1 | ALU 输入 A 选择：`0` = `rs1_data`，`1` = `PC`（用于 `auipc`） |
| `output` | `alu_src_b` | 1 | ALU 输入 B 选择：`0` = `rs2_data`，`1` = `imm` |
| `output` | `is_md` | 1 | 当前为 `M` 扩展乘除法指令 |
| `output` | `md_op` | 3 | 乘除法具体操作编码 |
| `output` | `is_branch` | 1 | 条件分支指令 (`beq/bne/blt/bge/bltu/bgeu`) |
| `output` | `branch_op` | 3 | 分支比较类型 (`funct3`) |
| `output` | `is_jal` | 1 | 无条件直接跳转 (`jal`) |
| `output` | `is_jalr` | 1 | 无条件寄存器间接跳转 (`jalr`) |
| `output` | `mem_read` | 1 | 数据存储器读使能 (`lb/lh/lw/lbu/lhu`) |
| `output` | `mem_write` | 1 | 数据存储器写使能 (`sb/sh/sw`) |
| `output` | `mem_width` | 3 | 访存宽度与符号扩展控制 (`funct3`) |
| `output` | `reg_write` | 1 | 通用寄存器堆写使能 |
| `output` | `wb_sel` | 2 | 写回数据源选择 (`WB_ALU / WB_MEM / WB_PC4 / WB_CSR`) |
| `output` | `csr_op` | 2 | CSR 操作类型 (`CSR_NOP / RW / RS / RC`) |
| `output` | `csr_imm_en` | 1 | `1` = CSR 操作数来自 5 位零扩展立即数 |
| `output` | `is_ecall` | 1 | 环境调用指令 (`ecall`) |
| `output` | `is_ebreak` | 1 | 断点指令 (`ebreak`) |
| `output` | `is_mret` | 1 | 机器模式异常返回指令 (`mret`) |
| `output` | `is_sys_inst` | 1 | CSR / ECALL / MRET；按全流水线排空规则串行化 |
| `output` | `illegal_inst` | 1 | 非法/未实现编码；写使能清零，随后产生故障停机标记 |

### 3. 立即数生成器（`imm_gen.v`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `inst` | 32 | 32 位指令机器码 |
| `input` | `imm_type` | 3 | 立即数格式选择信号 |
| `output` | `imm_out` | 32 | 扩展后的 32 位立即数 |

### 4. 通用寄存器堆（`regfile.v`）
> 32 × 32 位寄存器堆，`x0` 恒为 `0`；全上升沿时钟，内置同拍读写旁路（Write-First）。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟（上升沿写入） |
| `input` | `rst_n` | 1 | 全局复位 |
| `input` | `raddr1` | 5 | 读端口 1 地址 (`rs1`) |
| `input` | `raddr2` | 5 | 读端口 2 地址 (`rs2`) |
| `output` | `rdata1` | 32 | 读端口 1 数据（若 `we && waddr == raddr1 && waddr != 0`，直通 `wdata`） |
| `output` | `rdata2` | 32 | 读端口 2 数据（若 `we && waddr == raddr2 && waddr != 0`，直通 `wdata`） |
| `input` | `we` | 1 | 写使能（受 `wb_valid && wb_reg_write` 门控） |
| `input` | `waddr` | 5 | 写地址 (`rd`) |
| `input` | `wdata` | 32 | 写数据 (`wb_write_data`) |

### 5. 全局冒险检测与控制单元（`hazard_unit.v`）
> 参数 `ENABLE_FORWARDING` 固定 1 用于交付；可选无前递实验才实现 0 的 RAW 检测。必须与前递单元一致。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `id_valid` | 1 | `ID` 阶段指令有效标志 |
| `input` | `id_rs1` | 5 | `ID` 阶段源寄存器 1 |
| `input` | `id_rs2` | 5 | `ID` 阶段源寄存器 2 |
| `input` | `id_uses_rs1` | 1 | `ID` 阶段指令是否真正读取 `rs1` |
| `input` | `id_uses_rs2` | 1 | `ID` 阶段指令是否真正读取 `rs2` |
| `input` | `id_mem_write` | 1 | `ID` 阶段是否为 `Store` 指令（前递启用且仅 `rs2` 依赖前一条 `Load` 时，可通过 `MEM/WB -> MEM` 前递免除停顿） |
| `input` | `id_mem_read` | 1 | ID 是否为 Load（用于单端口结构冒险） |
| `input` | `id_is_sys_inst` | 1 | `ID` 阶段检测到系统指令（CSR / `ecall` / `mret`） |
| `input` | `ex_valid` | 1 | `EX` 阶段指令有效标志 |
| `input` | `ex_rd` | 5 | `EX` 阶段目标寄存器 |
| `input` | `ex_reg_write` | 1 | EX 是否写 GPR（无前递模式 RAW 检测） |
| `input` | `ex_mem_write` | 1 | EX 是否为 Store（结构冒险） |
| `input` | `ex_mem_read` | 1 | `EX` 阶段是否为 `Load` 指令 |
| `input` | `ex_is_sys_inst` | 1 | `EX` 阶段正在执行系统指令 |
| `input` | `mem_valid` | 1 | `MEM` 阶段指令有效标志 |
| `input` | `mem_reg_write` | 1 | MEM 是否写 GPR（无前递模式 RAW 检测） |
| `input` | `mem_rd` | 5 | MEM 目的寄存器编号 |
| `input` | `mem_is_sys_inst` | 1 | `MEM` 阶段正在传递系统指令 |
| `input` | `wb_valid` | 1 | WB 有效位（系统指令进入前排空） |
| `input` | `wb_is_sys_inst` | 1 | WB 是否为系统指令 |
| `input` | `ex_md_wait` | 1 | EX 为 M 指令且结果尚未完成；含启动当拍 |
| `input` | `ex_redirect_en` | 1 | `EX` 阶段确认需要控制流重定向 |
| `input` | `ex_stop` | 1 | EX 产生停机标记 |
| `input` | `stop_pending` | 1 | 停机标记正在向 WB 传递或已停机 |
| `output` | `stall_if` | 1 | 冻结 `PC` 寄存器 |
| `output` | `stall_id` | 1 | 冻结 `IF/ID` 寄存器 |
| `output` | `stall_ex` | 1 | 冻结 `ID/EX` 寄存器 |
| `output` | `flush_id` | 1 | 清空 `IF/ID` 寄存器为气泡 |
| `output` | `flush_ex` | 1 | 清空 `ID/EX` 寄存器为气泡 |
| `output` | `flush_mem` | 1 | 清空 `EX/MEM`；M 等待或 ECALL 另由顶层取消普通指令传递 |

### 6. 完整前递控制单元（`forwarding_unit.v`）
> 参数 `ENABLE_FORWARDING` 由顶层统一传入，交付固定 1；仅可选实验实现 0，此时所有流水线前递选择关闭并由 hazard 保证正确性。
> 前递选择放置在 `EX` 阶段所有操作数输入 MUX 之前，使 ALU、分支比较、JALR、乘除法器、CSR 和 Store 共享前递后的最新操作数。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `ex_rs1` | 5 | `EX` 阶段源寄存器 1 |
| `input` | `ex_rs2` | 5 | `EX` 阶段源寄存器 2 |
| `input` | `ex_valid` | 1 | EX 指令有效 |
| `input` | `ex_uses_rs1` | 1 | EX 真正读取 rs1 |
| `input` | `ex_uses_rs2` | 1 | EX 真正读取 rs2 |
| `input` | `mem_rs2` | 5 | `MEM` 阶段源寄存器 2（用于 `sw` 写数据前递） |
| `input` | `mem_mem_write` | 1 | MEM 指令为 Store；门控 Store 数据前递 |
| `input` | `mem_valid` | 1 | `EX/MEM` 阶段指令有效标志 |
| `input` | `mem_reg_write` | 1 | `EX/MEM` 阶段指令是否写回寄存器 |
| `input` | `mem_forward_valid` | 1 | `MEM` 阶段前递数据是否已就绪（本架构所有 `Load` 在 MEM 均为 `0`，统一从 WB 前递） |
| `input` | `mem_rd` | 5 | `EX/MEM` 阶段目标寄存器 |
| `input` | `wb_valid` | 1 | `MEM/WB` 阶段指令有效标志 |
| `input` | `wb_reg_write` | 1 | `MEM/WB` 阶段指令是否写回寄存器 |
| `input` | `wb_rd` | 5 | `MEM/WB` 阶段目标寄存器 |
| `output` | `fwd_a_sel` | 2 | `EX` 阶段操作数 A 前递选择 (`FWD_NONE / EXMEM / MEMWB`) |
| `output` | `fwd_b_sel` | 2 | `EX` 阶段操作数 B 前递选择 (`FWD_NONE / EXMEM / MEMWB`) |
| `output` | `fwd_mem_sel` | 1 | `MEM` 阶段 `sw` 写数据前递选择：`0` = 原始 `store_data`，`1` = `wb_write_data` |

## 4. 成员 B：模块端口

### 1. 算术逻辑单元（`alu.v`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `src_a` | 32 | 操作数 A |
| `input` | `src_b` | 32 | 操作数 B |
| `input` | `alu_op` | 4 | ALU 运算控制码 |
| `input` | `branch_op` | 3 | 分支比较条件 (`funct3`) |
| `output` | `alu_result` | 32 | 32 位计算结果 |
| `output` | `branch_cond_true` | 1 | 条件分支比较是否成立 |

### 2. 分支与控制流重定向结算单元（`branch_resolve.v`）
> 统一计算所有控制流指令的真实目标地址（含 `JALR` 最低位清零 `~32'd1`），并与 `IF` 阶段传递下来的预测目标对比，生成精确重定向信号。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `ex_valid` | 1 | `EX` 阶段指令有效标志 |
| `input` | `ex_fire` | 1 | 本拍 EX 指令完成且允许结算；停机/故障指令不送普通分支结算 |
| `input` | `ex_pc` | 32 | `EX` 阶段当前指令 `PC` |
| `input` | `ex_pc_plus4` | 32 | `EX` 阶段当前指令 `PC + 4` |
| `input` | `ex_imm` | 32 | 符号扩展后的立即数偏移量 |
| `input` | `ex_rs1_fwd` | 32 | 经过前递后的 `rs1` 值（供 `jalr` 计算基址） |
| `input` | `ex_is_branch` | 1 | 条件分支指令标志 |
| `input` | `ex_branch_cond_true` | 1 | ALU 输出的条件比较结果 |
| `input` | `ex_is_jal` | 1 | `jal` 指令标志 |
| `input` | `ex_is_jalr` | 1 | `jalr` 指令标志 |
| `input` | `ex_is_ecall` | 1 | `ecall` 指令标志 |
| `input` | `ex_is_mret` | 1 | `mret` 指令标志 |
| `input` | `csr_mtvec` | 32 | 来自 `CSR_File` 的异常入口地址 |
| `input` | `csr_mepc` | 32 | 来自 `CSR_File` 的异常返回地址 |
| `input` | `ex_pred_next_pc` | 32 | `IF` 阶段做出的预测下一条指令地址 |
| `output` | `ex_actual_taken` | 1 | 分支/跳转指令实际是否发生跳转 |
| `output` | `ex_actual_target` | 32 | 实际分支候选目标（条件分支即使未跳也输出 PC+imm；JALR 已清 bit 0） |
| `output` | `ex_bpu_update_en` | 1 | `ex_fire && ex_valid && (ex_is_branch || ex_is_jal || ex_is_jalr)` |
| `output` | `ex_redirect_en` | 1 | 有效结算时，预测下一 PC 与真实下一 PC 不匹配，或执行 ECALL/MRET |
| `output` | `ex_redirect_pc` | 32 | 最终送往 `PC MUX` 的正确下一条指令地址 |

### 3. `M` 扩展乘除法器（`mul_div.v`）
> 采用 `start / busy / done` 握手；上升沿接受 `start` 并锁存操作数，`busy` 为寄存状态。顶层用 `ex_md_wait` 在启动当拍即阻塞 EX，而非仅使用 `busy`。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 全局复位 |
| `input` | `start` | 1 | `rst_n && ex_valid && ex_is_md && !busy && !done && !stop_pending`；空闲边沿接受一次 |
| `input` | `md_op` | 3 | 乘除法操作码 (`MD_MUL ~ MD_REMU`) |
| `input` | `src_a` | 32 | 被乘数 / 被除数（前递后） |
| `input` | `src_b` | 32 | 乘数 / 除数（前递后） |
| `output` | `busy` | 1 | 已接受请求且运算尚未结束；不直接作为流水线阻塞条件 |
| `output` | `done` | 1 | 运算完成脉冲（拉高 1 拍，指示 `result` 有效并解除阻塞） |
| `output` | `result` | 32 | 32 位乘除法结果（严格符合 RISC-V 除零与有符号溢出规范） |

### 4. 访存字节对齐与符号扩展单元（`lsu_align.v`）
> 自然对齐；非对齐访问生成故障停机标记。纯组合模块，EX 实例检查地址，MEM 实例对齐写数据和扩展读结果；顶层负责实际 DMEM 读/写请求。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `addr_low2` | 2 | 访存物理地址最低 2 位 (`addr[1:0]`) |
| `input` | `mem_read` | 1 | 读使能 |
| `input` | `mem_write` | 1 | 写使能 |
| `input` | `mem_width` | 3 | 访存宽度与符号扩展控制 (`funct3`) |
| `output` | `misaligned_err` | 1 | 有效半字访问 addr[0]!=0 或字访问 addr[1:0]!=0 |
| `input` | `store_data_in` | 32 | 经过前递后的写数据 (`rs2_data`) |
| `output` | `dmem_we` | 4 | 字节写掩码；非对齐或非 Store 时为 0，顶层再次门控 |
| `output` | `dmem_wdata` | 32 | 按字节位置移位对齐后的 32 位写入数据 |
| `input` | `dmem_rdata` | 32 | 从 `DMEM` 读出的 32 位原始整字 |
| `output` | `load_data_out` | 32 | 截取并完成符号/零扩展后的 32 位最终读取结果 |

### 5. 特权状态寄存器模块（`csr_file.v`）
> 遵循 RISC-V 规范：`CSRRS` / `CSRRC` 当源寄存器编号 `rs1 == 5'd0`（或立即数版本 `uimm == 5'd0`）时，**仅执行读取，不触发 CSR 写入副作用**。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 全局复位 |
| `input` | `ex_valid` | 1 | `EX` 阶段指令有效标志（门控所有 CSR 状态修改） |
| `input` | `ex_fire` | 1 | 本拍有效 CSR/ECALL/MRET 被接受执行；状态只更新一次 |
| `input` | `csr_addr` | 12 | CSR 访问地址 |
| `input` | `csr_op` | 2 | CSR 操作类型 (`CSR_NOP / RW / RS / RC`) |
| `input` | `csr_re_mask` | 1 | CSRRW/CSRRWI 且 rd=x0 时为 0；其余 CSR 指令为 1 |
| `input` | `csr_we_mask` | 1 | 实际写使能（`CSR_RW` 为 `1`；`CSR_RS/RC` 仅当 `rs1_or_uimm != 5'd0` 时为 `1`） |
| `input` | `csr_wdata` | 32 | CSR 写入操作数（`rs1_data` 或 5 位立即数零扩展值） |
| `output` | `csr_rdata` | 32 | 读出的 CSR 旧值；读掩码为 0 时可返回 0，非法地址返回 0 但必须报告访问错误 |
| `output` | `csr_access_err` | 1 | 访问不支持的 CSR 或请求写只读 CSR；纯组合判定，不修改状态 |
| `input` | `is_ecall` | 1 | `EX` 阶段触发 `ecall`（写入 `mepc <= ex_pc`、`mcause <= 11`，更新 `mstatus`） |
| `input` | `is_mret` | 1 | `EX` 阶段执行 `mret`（恢复 `mstatus` 状态） |
| `input` | `ex_pc` | 32 | 当前 `ecall` 指令的 `PC` |
| `input` | `wb_inst_retire` | 1 | `WB` 阶段有效非异常指令退休（驱动 `minstret` 计数器 `+1`） |
| `input` | `halt` | 1 | 已停机；冻结周期与退休计数 |
| `output` | `mtvec_out` | 32 | 直连 `branch_resolve`，供 `ecall` 跳转使用 |
| `output` | `mepc_out` | 32 | 直连 `branch_resolve`，供 `mret` 返回使用 |

### 6. ALU / 控制流补充约定

条件分支比较使用前递后的两个寄存器，`alu_src_a=0, alu_src_b=0`；分支目标由 `branch_resolve` 计算，不复用选择立即数后的比较输入。普通下一 PC：taken 则实际 target，否则 PC+4；每条正常完成指令可比较 `ex_pred_next_pc` 与真实下一 PC。ECALL/MRET 总是重定向。顶层另行检查实际目标的对齐，并在故障时屏蔽普通重定向和 BPU 更新；候选目标计算不能依赖被故障屏蔽的 fire。BTB/BHT 初始 invalid/弱不跳；建议直映、完整 tag、索引取 PC[2+:log2(entries)]，表项数量 M0 确认。BHT 对条件分支使用饱和计数；跳转采用 taken 更新；P0 模式不预测跳转。动态模式以完整下一 PC 判定误预测，性能统计以实际控制流指令为分母。

## 5. 成员 C：数据汇聚与段间寄存器

### 5.1 数据汇聚

- `mem_forward_valid = mem_valid && mem_reg_write && !mem_mem_read && (mem_stop_reason == STOP_NONE)`；根据 `ex_mem_wb_sel` 选择 ALU/M、PC+4 或 CSR 旧值。Load 只由 WB→EX 提供数据（保留一拍 load-use 停顿）。
- `wb_write_data` 由 `mem_wb_wb_sel` 选择 ALU/M、扩展后的 Load、PC+4 或 CSR 旧值；送到寄存器堆、EX 前递 MUX 与 MEM Store 数据前递 MUX。
- 顶层先完成 rs1/rs2 的前递，再做 ALU src MUX；Store 原始写数据取前递后 rs2，而不是 ALU 的 src_b（Store 的 ALU src_b 为立即数）。

### 5.2 段间字段（沿用 v2.1 修订方案）

以下字段使用命名规则 `段前缀_字段名`；字段组按位宽列出，不要求必须打包成单根 vector。新增字段为了有效门控、系统串行化和停机原因传递。`pipe_regs.v` 可定义四个独立寄存器模块，模块具体名称由 C 在 M0 发布统一 Verilog 声明；禁止隐式 net。各组输入为上一级对应字段，输出为该组字段；`clk/rst_n` 公共，stall/flush 如控制表。

#### IF/ID — 129 bits

| 字段 | 位宽 |
|---|---:|
| `if_id_valid` | 1 |
| `if_id_pc` | 32 |
| `if_id_pc_plus4` | 32 |
| `if_id_inst` | 32 |
| `if_id_pred_next_pc` | 32 |

#### ID/EX — 254 bits

| 字段 | 位宽 |
|---|---:|
| `id_ex_valid` | 1 |
| `id_ex_pred_next_pc` | 32 |
| `id_ex_pc` | 32 |
| `id_ex_pc_plus4` | 32 |
| `id_ex_rdata1` | 32 |
| `id_ex_rdata2` | 32 |
| `id_ex_imm` | 32 |
| `id_ex_rs1` | 5 |
| `id_ex_rs2` | 5 |
| `id_ex_rd` | 5 |
| `id_ex_csr_addr` | 12 |
| `id_ex_alu_op` | 4 |
| `id_ex_alu_src_a` | 1 |
| `id_ex_alu_src_b` | 1 |
| `id_ex_is_md` | 1 |
| `id_ex_md_op` | 3 |
| `id_ex_is_branch` | 1 |
| `id_ex_branch_op` | 3 |
| `id_ex_is_jal` | 1 |
| `id_ex_is_jalr` | 1 |
| `id_ex_mem_read` | 1 |
| `id_ex_mem_write` | 1 |
| `id_ex_mem_width` | 3 |
| `id_ex_csr_op` | 2 |
| `id_ex_csr_imm_en` | 1 |
| `id_ex_is_ecall` | 1 |
| `id_ex_is_ebreak` | 1 |
| `id_ex_is_mret` | 1 |
| `id_ex_is_sys_inst` | 1 |
| `id_ex_reg_write` | 1 |
| `id_ex_wb_sel` | 2 |
| `id_ex_uses_rs1` | 1 |
| `id_ex_uses_rs2` | 1 |
| `id_ex_illegal_inst` | 1 |

#### EX/MEM — 183 bits

| 字段 | 位宽 |
|---|---:|
| `ex_mem_valid` | 1 |
| `ex_mem_pc` | 32 |
| `ex_mem_alu_result` | 32 |
| `ex_mem_store_data` | 32 |
| `ex_mem_pc_plus4` | 32 |
| `ex_mem_csr_rdata` | 32 |
| `ex_mem_rs2` | 5 |
| `ex_mem_rd` | 5 |
| `ex_mem_mem_read` | 1 |
| `ex_mem_mem_write` | 1 |
| `ex_mem_mem_width` | 3 |
| `ex_mem_reg_write` | 1 |
| `ex_mem_wb_sel` | 2 |
| `ex_mem_is_sys_inst` | 1 |
| `ex_mem_stop_reason` | 3 |

#### MEM/WB — 173 bits

| 字段 | 位宽 |
|---|---:|
| `mem_wb_valid` | 1 |
| `mem_wb_pc` | 32 |
| `mem_wb_alu_result` | 32 |
| `mem_wb_load_data` | 32 |
| `mem_wb_pc_plus4` | 32 |
| `mem_wb_csr_rdata` | 32 |
| `mem_wb_rd` | 5 |
| `mem_wb_reg_write` | 1 |
| `mem_wb_wb_sel` | 2 |
| `mem_wb_is_sys_inst` | 1 |
| `mem_wb_stop_reason` | 3 |

复位/冲刷时全部字段置 0（IF/ID inst 置 INST_NOP）；有效标记清 0。ECALL 不锁存有效 EX/MEM。stop 标记在 EX/MEM/MEM/WB 保持 valid=1 以便传递，但所有普通写使能为 0，最终不退休。WB 保存 `is_sys_inst` 是为了串行化排空判定。

## 6. 存储器与 CPU 顶层

### 6.1 单端口同步 BRAM（M0 建议冻结方案）

统一使用单时钟、同步读、边沿接收地址、边沿后产生读数据、禁用时输出保持、无额外输出寄存器。IMEM 和 DMEM 独立（Harvard），DMEM 自身为单逻辑端口。仿真 RAM 与 FPGA 包装器必须遵循完全相同的接口时序；不要在同一配置下混用组合读与同步读。

**IMEM**：复位令 pc=RESET_PC、if_valid=0，复位释放首个边沿请求 RESET_PC（而不是 RESET_PC+4）。此边沿后 pc、imem_rdata 对齐，if_valid=1。正常时 `pc_next=if_pred_next_pc`，`imem_en=1`，同一边沿将旧 pc/旧指令/旧预测记录进 IF/ID，并请求下一地址；stall 时读使能 0、PC 保持、BRAM 输出保持。EX 重定向优先于 stall，同一边沿请求目标且冲刷 IF/ID、ID/EX，下一周期目标指令有效。stop_fetch 优先于普通请求，停机期间不发读请求。pc_bpu 输出实际 imem_en。

**DMEM**：Load 地址与读使能由有效 EX 在完成边沿送给 RAM；边沿后 EX/MEM 地址元数据与 dmem_rdata 对齐，在 MEM 周期经 LSU 扩展，下一边沿 MEM/WB 锁存。Store 只在有效 MEM 周期形成写掩码和写数据，在结束边沿写一次。若 Store 正在 EX 而 Load 在 ID，冒险单元提前停一拍，保证下一周期不会同时发出 Load/Store 请求。任何情况下都不靠 FPGA read-during-write 行为保证正确性。

```text
周期                C1          C2          C3          C4
普通 Load           EX(req)     MEM(data)   WB          -
依赖 Load 的 ALU    ID(stall)   ID          EX(fwd)     MEM

周期                C1          C2          C3          C4
Store               EX          MEM(write)  WB          -
紧随的 Load         ID(stall)   ID          EX(req)     MEM(data)

周期                C1          C2          C3          C4
Load                EX(req)     MEM(data)   WB          -
仅 rs2 依赖的 Store ID          EX          MEM(fwd)    WB
```

上表 `req/write` 发生在该列周期结束的上升沿，`data` 在周期内有效。Store 已在 MEM 时，即使 EX 等待或重定向，也不能错误屏蔽该较老 Store。EX Load 请求需 `ex_fire && ex_mem_read && !ex_stop`；MEM Store 请求需 `rst_n && mem_valid && mem_mem_write && mem_stop_reason==STOP_NONE && !halt`。互斥断言 `!(dmem_re && |dmem_we)`。`dmem_en` 为实际读写请求 OR；`dmem_we` 为 0 时绝不写。MMIO 包装器按同一固定一拍读、边沿写协议响应；默认无 wait-state。对变延迟设备的 ready/valid 总线不在本版范围内。

RAM 以字节地址对外，内部按 addr[31:2] 及已确认的地址范围索引；小端，byte lane 0 对应最低地址。半字/字必须自然对齐。SoC 地址映射、存储容量、MMIO 列表、镜像装载方式由 C 在 M0 提交；不得静默截断越界地址用于正式测试。

### 6.2 CPU 核心顶层（`cpu_top.v`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 系统主时钟 |
| `input` | `rst_n` | 1 | 系统同步复位 |
| `output` | `imem_addr` | 32 | 指令存储器读地址（直连 `pc_next`） |
| `output` | `imem_en` | 1 | 来自 pc_bpu 的实际读请求使能，非简单 `!stall_if` |
| `input` | `imem_rdata` | 32 | 从指令存储器读出的 32 位指令 |
| `output` | `dmem_addr` | 32 | Load 时为 EX 字节地址，Store 时为 MEM 字节地址；RAM 包装器自行转换为字索引 |
| `output` | `dmem_en` | 1 | 数据存储器/MMIO 总片选使能 |
| `output` | `dmem_re` | 1 | 数据存储器/MMIO 显式读使能 |
| `output` | `dmem_we` | 4 | 4 位字节写掩码 |
| `output` | `dmem_wdata` | 32 | 写入数据存储器/MMIO 的 32 位对齐数据 |
| `input` | `dmem_rdata` | 32 | 从数据存储器/MMIO 读回的 32 位数据 |
| `output` | `halt` | 1 | 停止标记到达 WB 后置 1 并保持到复位；EBREAK 为正常测试结束，其余为故障 |
| `output` | `debug_wb_valid` | 1 | 普通非异常指令退休事件；不包含 ECALL 与停机标记 |
| `output` | `debug_wb_pc` | 32 | 调试接口：`WB` 阶段退休指令的 `PC` |
| `output` | `debug_wb_rf_we` | 1 | 调试接口：`WB` 阶段通用寄存器实际写使能 |
| `output` | `debug_wb_rf_wnum` | 5 | 调试接口：`WB` 阶段写入的寄存器编号 |
| `output` | `debug_wb_rf_wdata` | 32 | 调试接口：`WB` 阶段写入的寄存器数据 |
| `output` | `halt_reason` | 3 | STOP_* 编码；halt 有效时可读 |
| `output` | `halt_pc` | 32 | 停机标记的指令 PC |
| `output` | `debug_trap_valid` | 1 | ECALL 的 EX 异常事件，非退休；P2 |
| `output` | `debug_trap_pc` | 32 | 发生 ECALL 的 PC |
| `output` | `debug_trap_cause` | 32 | ECALL cause=11 |

`halt_reason/pc` 是停机后的稳定状态；`debug_wb_*` 在 WB 提交边沿采样，`debug_wb_rf_we` 为实际 GPR 写使能。`debug_trap_*` 在 EX trap 边沿采样。整核 TB 还应监视 `dmem_en/we/addr/wdata` 记录 Store，避免只比较 GPR。接口不承诺 RVFI 或通用 DiffTest ABI；C 根据参考模型适配并记录取样时序。

### 6.3 SoC 与板级展示接口（P0，建议映射待 M0 确认）

以下为建议值，不是已冻结板卡约束。C 负责 `soc_top.v`、MMIO 与板级 XDC；CPU 核心接口不变。建议在支持这些外设的板卡上使用：

| 字节地址（建议） | 寄存器 | 访问 | 说明 |
|---|---|---|---|
| `0x40000000` | SWITCH | RO | 拨码开关状态，零扩展为 32 位 |
| `0x40000004` | BUTTON | RO | 同步/消抖按键电平，零扩展为 32 位 |
| `0x40000008` | LED | RW | 输出寄存器，低位映射 LED |
| `0x4000000C` | SEG | RW | 显示寄存器，低 16 位建议按四位十六进制显示 |

建议外部逻辑端口为 `clk`、`rst_n`、`sw[N-1:0]`、`btn[B-1:0]`、`led[L-1:0]`、`seg[6:0]`、`an[D-1:0]`，确切位宽、极性、时钟及引脚由实际板卡决定。使用单系统时钟及 clock enable 进行扫描/消抖；外部输入需同步。MMIO 读响应与 BRAM 一样在请求边沿后有效，读源选择必须锁存以匹配 Load 数据；LED/SEG 写入按 byte mask 更新，未写 byte 保持，复位清零。建议对 RO 写与未映射地址采用确定性故障策略，M0 与核心 stop 机制共同确定，不默默别名到 RAM。最终演示程序需与链接脚本及本地址表一致。

板级输入只服务复位、程序交互和展示；禁止把预测器模式或前递使能接到拨码开关/按键。配置参数在生成 bitstream 前确定。性能计数若未实现 CSR，可先由 TB 统计或独立计数器实现，计数器不得成为 P0 的依赖。

## 7. v2.0 → v2.1 修订摘要

- 保持 A/B/C 模块所有权和原公共编码；补充阶段完成事件、系统串行化、停机/故障路径、关闭前递模式及单端口结构冒险。
- 原 ID/EX 字段实际 251 bits；增加两个源使用位及非法指令位后为 254。EX/MEM 用 3 位 stop_reason 替代 1 位 is_ebreak，变为 183；MEM/WB 同样替换并增系统指令位，变为 173；IF/ID 保持 129。
- LSU 负责组合对齐、扩展与错误检测，实际 DMEM 使能归顶层；CSR 添加读掩码、非法访问和停机计数门控；分支与 M 使用明确的完成时序。
- 保留单个 DMEM 地址端口，固定同步读；新增 hazard 结构停顿，不引入双端口碰撞依赖。

## 8. v2.2 课程交付调整与 M0 确认

v2.2 不重定义核心模块端口或段间字段：明确综合期 BPU 配置、完整前递固定交付、可选对照实验非必做；将最小 MMIO/板级展示前移到 P0。

| 事项 | 负责人 | 验收 |
|---|---|---|
| 本稿新增信号与位宽、Verilog 声明 | A/B/C | 三人评审，模块空壳编译、无隐式 net |
| IMEM/DMEM 真实同步时序、首拍及冲突气泡 | A/C | RTL 波形 + FPGA RAM 仿真模型一致 |
| BPU 表容量、tag、更新/复位策略 | A | 确定参数及冲突测试 |
| M 延迟、CSR 清单与 stop/trap 语义 | B/C | 指向性测试与参考模型适配 |
| SoC 地址映射/容量、工具链、板卡 | C | linker/镜像、TB 与 FPGA 一致 |

以上未经过实际实现验证；批准后方可标记为接口冻结版。
