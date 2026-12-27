# Interface — RTL 接口与时序契约

> 本文记录模块端口、公共宏及跨模块时序。程序镜像与链接地址见 [Programs.md](Programs.md)。

> 第 6.3 节是现有板级接口。[第 6.4 节](#uart-boot-interface)为已实现的串口引导配置，见 [SoC](../rtl/soc/soc_top.v)。

## 1. 全局约定

- 单时钟 `clk`，上升沿同步设计；`rst_n` 同步低有效，所有外部状态写入均受 `rst_n` 门控。
- `if_ / id_ / ex_ / mem_ / wb_` 表示各流水级；`if_id_ / id_ex_ / ex_mem_ / mem_wb_` 表示段间寄存器输出字段。控制信号高有效，选择器以 `_sel` 结尾。
- 寄存器堆采用双组合读、单同步写；`x0` 恒零（读零、写忽略），WB 同拍读写旁路始终启用。
- 所有有效位由取指单元或段间寄存器维护：流水线气泡 `valid = 0`，真实 NOP 指令 `valid = 1`。
- 公共头文件 `rtl/include/riscv_defines.vh` 由 C 维护，修改需全员评审：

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

| 参数 | 取值 | 说明 |
|---|---|---|
| `ENABLE_FORWARDING` | `1`（交付）；`0`（可选对照） | 设为 `0` 时，若 ID 需要读取 EX 或 MEM 中尚未写回的非零寄存器，[冒险单元](../rtl/control/hazard_unit.v)会暂停 ID。整核测试见 [`tb_top` 的 `no_fwd` 实例](../tb/core/tb_top.v)。 |
| `BPU_MODE` | `0`（P0 默认）/ `2`（P1 目标）/ `1`（可选） | `0` = 静态不跳转，`2` = BTB + 2-bit BHT，`1` = BTB + 1-bit BHT |
| `ENABLE_M` | `0` / `1`（默认 `0`） | 为 `0` 时 M 扩展编码判为非法指令 |
| `ENABLE_CSR` | `0` / `1`（默认 `0`） | 为 `0` 时 CSR/`ECALL`/`MRET` 判为非法指令；`EBREAK` 始终保留 |
| `RESET_PC` | 32 位（默认 `32'h0000_0000`） | `pc_bpu` 复位地址，须与 SoC 镜像基址一致 |

上表列出 RTL 参数的默认值。板级顶层在综合时覆盖这些参数，见[串口配置](#uart-boot-interface)。

## 2. 流水线控制、握手与副作用

### 2.1 核心事件与优先级

- `ex_md_wait = ex_valid && ex_is_md && ex_md_op[2] && !div_done`。
- `ex_stop` 表示 `rst_n && ex_valid && !ex_md_wait && !stop_pending` 且当前 EX 指令触发 `EBREAK` 或硬件故障（非法指令、非对齐访存/跳转、非法 CSR 访问）。检测到 `ex_stop` 后立即冲刷年轻指令并锁存 `stop_pending`、停止取指，停机标记自身继续沿流水线传递至 WB，同拍屏蔽普通分支重定向与 CSR 副作用。
- `ex_fire = rst_n && ex_valid && !ex_md_wait && !stop_pending && !ex_stop`，表示本拍 EX 指令正常完成且允许产生控制流重定向、Load 读请求或 CSR 更新。**注意**：故障判定信号（`ex_target_misaligned`、`csr_access_err`、`misaligned_err`）只能由 `ex_valid` 门控，严禁依赖 `ex_fire`，以免形成组合环。
- `ex_ecall_event = ex_fire && ex_is_ecall`，触发异常跳转与 CSR 更新，EX/MEM 插入气泡，输出独立 trap 事件且不计入 `minstret`。
- `wb_inst_retire = rst_n && wb_valid && (wb_stop_reason == STOP_NONE) && !halt`；写 GPR 还需满足 `wb_reg_write && wb_rd != 5'd0`。停机标记到达 WB 后置位 sticky `halt`，锁存原因与 PC，不计入退休，复位清除。
- **控制优先级**：复位 > `halt`/`stop_pending` > `ex_stop` > 有效 EX 重定向（分支/`MRET`/`ECALL`） > EX 除法等待 > ID 系统串行化 > 结构/数据冒险 > 正常流动。单个寄存器内 `flush` 优先于 `stall`。

| 条件（自上而下优先匹配） | PC / IMEM | IF/ID | ID/EX | EX/MEM | MEM/WB |
|---|---|---|---|---|---|
| 复位 | `PC=RESET_PC`，无读请求 | 清空 | 清空 | 清空 | 清空 |
| `halt` / `stop_pending`（无新 stop） | 保持、禁止读 | 清空 | 清空 | 清空 | 已有 MEM 继续流入，`halt` 后无效 |
| EX 产生 `ex_stop` | 保持、禁止读 | 清空 | 清空 | 锁存 stop 标记 | 更新 |
| EX 重定向（分支/`JAL`/`JALR`/`MRET`） | 目标地址发读请求 | 清空 | 清空 | 更新 | 更新 |
| EX 执行 `ECALL` | 目标地址发读请求 | 清空 | 清空 | 清空 | 更新 |
| EX 除法等待 | 保持、禁止读 | 保持 | 保持 | 清空 | 更新 |
| ID 系统指令等待较老指令排空 | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| 系统指令在 EX/MEM/WB | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| Load 或乘法结果相关 / 无前递 RAW / 单端口冲突 | 保持、禁止读 | 保持 | 清空 | 更新 | 更新 |
| 正常（含除法 `div_done` 且无其他冒险） | 正常取指 | 更新 | 更新 | 更新 | 更新 |

> 说明：表中“更新”指锁存上一级有效字段；`flush_mem` 仅在 EX→MEM 边界插入气泡，不影响较老 MEM 指令本拍正在进行的访存；系统指令在 EX/MEM/WB 的判定需与对应级的 `valid` 相与。

### 2.2 数据相关与结构冒险

- **Load 与乘法结果相关（`ENABLE_FORWARDING = 1`）**：若 EX 为 Load 或乘法，且 `ex_rd != 0`，且与 ID 真正读取的 `rs1`/`rs2` 冲突，则停顿 1 拍。**Store 写数据例外**：当 ID 为 Store 且仅 `rs2` 与 EX 的 Load 或乘法冲突（`rs1` 地址寄存器不冲突）时，免停顿，Store 进入 MEM 时由 MEM/WB → MEM 前递提供写数据（例如 `lw x5, 0(x1); sw x5, 0(x2)` 不停顿，而 `lw x5, 0(x1); sw x2, 0(x5)` 必须停顿 1 拍）。
- **无前递对照（`ENABLE_FORWARDING = 0`，可选）**：ID 真正读取的任一非零源寄存器与 EX 或 MEM 阶段写 GPR 的 `rd` 匹配即冻结 ID 并插气泡（WB 依赖寄存器堆同拍旁路，无需停顿），此时不启用 Store `rs2` 例外。
- **单端口结构冒险**：`id_valid && id_mem_read && ex_valid && ex_mem_write` 时在 ID 插 1 拍气泡，确保 Load 与较老 Store 不会在同周期竞争单端口 DMEM。该规则在所有配置下均启用。
- **前递优先级**：MEM → EX 优先于 WB → EX；`x0` 恒零。检查到最新 MEM 写者匹配但数据未就绪（MEM 为 Load 或乘法）时，严禁回退使用同 `rd` 的较旧 WB 数据。Store 地址（`rs1`）与 Store 写数据（`rs2`）分别前递。

### 2.3 M 扩展的发射与完成

乘法每拍可发射一条。EX 在 `ex_fire && ex_is_mul && !flush_mem` 时锁存前递后的操作数及取高位标志。下一拍 `mem_mul_valid` 与 EX/MEM 中的 PC、rd 和写回控制对齐，MEM 计算乘积并在拍末写入 MEM/WB 的 ALU 结果字段。连续乘法可连续保持有效，下一条指令引起的 `flush_mem` 只影响即将进入 MEM 的指令。乘法不会置位 `ex_md_wait`。

除法与取余独占 EX。从启动拍起冻结 IF、ID、EX。普通请求按被除数幅值的有效字节数迭代 4、8、12 或 16 拍，期间 `div_busy=1`。除数幅值为 0 或 1，或被除数幅值小于除数时，启动后下一拍直接置 `div_done=1`，全程 `div_busy=0`。两条路径都在 `div_done=1` 的交付拍解除除法阻塞，拍末将 `div_result` 锁存进 EX/MEM。总占用见[架构说明第 3.3 节](Architecture.md)。独立除法可在前一条乘法经过 MEM 时启动。同步复位清除乘法有效位并取消除法。

### 2.4 CSR、异常与停机

ID 中的系统指令（CSR/`ECALL`/`MRET`）需等待 EX、MEM、WB 全部排空后进入 EX；系统指令在 EX/MEM/WB 期间阻塞年轻指令进入 EX（`ECALL`/`MRET` 重定向优先于普通串行化）。CSR 在 `ex_fire` 时读取旧值并单次更新，旧值经 EX/MEM 传至 WB 写回。`CSRRW(I)` 始终写 CSR，当 `rd == x0` 时不读；`CSRRS(I)`/`CSRRC(I)` 仅当 `rs1/uimm != 0` 时写 CSR。

- **最小 CSR 清单（M0 确认）**：`mstatus`（`0x300`，MIE/MPIE，MPP 固定 M）、`mtvec`（`0x305`，Direct 模式，BASE 4 字节对齐）、`mepc`（`0x341`，低两位恒 0）、`mcause`（`0x342`）、`mhartid`（`0xF14`，只读 0）、`mcycle`/`minstret`（`0xB00`/`0xB02`）及高 32 位 `mcycleh`/`minstreth`（`0xB80`/`0xB82`）。访问未实现 CSR 或写只读 CSR 触发 `STOP_CSR`。
- **`ECALL` / `MRET`**：`ECALL` 写入 `mepc <= ex_pc`、`mcause <= 11`、`MPIE <= MIE`、`MIE <= 0` 并跳转 `mtvec`；`MRET` 恢复 `MIE <= MPIE`、`MPIE <= 1` 并跳转 `mepc`。
- **性能计数器**：`mcycle` 每个运行周期加 1，`minstret` 在 `wb_inst_retire` 时加 1；软件写入对应计数器时写入优先；进入 `halt` 后冻结计数。
- **故障与停机**：非对齐跳转仅在实际发生跳转时检测（`IALIGN = 32`，`JALR` 清 bit 0 后仍需检查 bit 1）。触发停机的指令不得修改 GPR/CSR/DMEM 或更新 BPU，年轻指令禁止产生任何副作用。`debug_trap_valid` 仅报告 `ECALL`，与 `debug_wb_valid` 互斥。

## 3. 成员 A：模块端口

### 3.1 取指与分支预测单元（`pc_bpu.v`）

> 参数：`RESET_PC = 32'h0000_0000`，`BPU_MODE = 0`（0=静态不跳转，2=BTB+2-bit BHT，1=可选 1-bit BHT）。
> 采用地址前移（`pc_next` 直连 IMEM 地址端）适配同步读 BRAM。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 同步低有效复位（复位后 `pc` 初始化为 `RESET_PC`） |
| `input` | `stall_if` | 1 | 冻结 `PC` 寄存器更新 |
| `input` | `stop_fetch` | 1 | 停机标记已产生或已停机，禁止发出新取指请求 |
| `input` | `ex_redirect_en` | 1 | EX 阶段确认控制流重定向（分支预测失误、`jalr` 失误、`ecall`、`mret`） |
| `input` | `ex_redirect_pc` | 32 | EX 阶段送回的重定向目标地址（优先级最高） |
| `input` | `ex_bpu_update_en` | 1 | EX 阶段有效分支/跳转指令结算完毕，使能更新 BTB/BHT |
| `input` | `ex_pc` | 32 | EX 阶段分支指令自身 `PC`（用于索引更新 BTB/BHT） |
| `input` | `ex_actual_taken` | 1 | EX 阶段真实跳转方向 |
| `input` | `ex_actual_target` | 32 | EX 阶段真实跳转目标地址 |
| `output` | `pc` | 32 | 当前正在取指的 `PC` 值 |
| `output` | `pc_plus4` | 32 | 当前 `PC + 4` |
| `output` | `pc_next` | 32 | 下一拍即将锁存的 `PC`（直连 IMEM 地址端） |
| `output` | `imem_en` | 1 | 本拍实际取指请求使能（综合首拍填充、重定向与停机优先级） |
| `output` | `if_valid` | 1 | 当前 `pc` 与 `imem_rdata` 对齐且有效（复位释放首拍请求后置 1） |
| `output` | `if_pred_next_pc` | 32 | 预测下一条指令地址（命中且预测跳时为 `BTB_target`，否则 `pc_plus4`） |

### 3.2 指令译码器（`decoder.v`）

> 参数：`ENABLE_M = 0`，`ENABLE_CSR = 0`（由顶层统一传入）。
> 纯组合逻辑译码器；显式输出 `uses_rs1`/`uses_rs2` 以避免立即数字段误触发冒险；非法/未实现编码拉高 `illegal_inst` 并清零所有写使能。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `inst` | 32 | 来自 IF/ID 寄存器的 32 位指令 |
| `output` | `rs1` | 5 | 源寄存器 1 编号（`inst[19:15]`） |
| `output` | `rs2` | 5 | 源寄存器 2 编号（`inst[24:20]`） |
| `output` | `rd` | 5 | 目标寄存器编号（`inst[11:7]`） |
| `output` | `uses_rs1` | 1 | 当前指令是否真正读取 `rs1` |
| `output` | `uses_rs2` | 1 | 当前指令是否真正读取 `rs2`（I/Load/JALR/U/J 型为 0） |
| `output` | `csr_addr` | 12 | CSR 寄存器地址（`inst[31:20]`） |
| `output` | `imm_type` | 3 | 立即数类型编码（`IMM_I ~ IMM_Z`） |
| `output` | `alu_op` | 4 | ALU 运算操作码 |
| `output` | `alu_src_a` | 1 | ALU 输入 A 选择：`0` = `rs1_data`，`1` = `PC`（`auipc`） |
| `output` | `alu_src_b` | 1 | ALU 输入 B 选择：`0` = `rs2_data`，`1` = `imm` |
| `output` | `is_md` | 1 | M 扩展乘除法指令标志 |
| `output` | `md_op` | 3 | 乘除法操作码 |
| `output` | `is_branch` | 1 | 条件分支指令（`beq/bne/blt/bge/bltu/bgeu`） |
| `output` | `branch_op` | 3 | 分支比较类型（`funct3`） |
| `output` | `is_jal` | 1 | 无条件直接跳转（`jal`） |
| `output` | `is_jalr` | 1 | 无条件间接跳转（`jalr`） |
| `output` | `mem_read` | 1 | 数据存储器读使能（`lb/lh/lw/lbu/lhu`） |
| `output` | `mem_write` | 1 | 数据存储器写使能（`sb/sh/sw`） |
| `output` | `mem_width` | 3 | 访存宽度与符号扩展控制（`funct3`） |
| `output` | `reg_write` | 1 | 通用寄存器堆写使能 |
| `output` | `wb_sel` | 2 | 写回数据源选择（`WB_ALU / WB_MEM / WB_PC4 / WB_CSR`） |
| `output` | `csr_op` | 2 | CSR 操作类型（`CSR_NOP / RW / RS / RC`） |
| `output` | `csr_imm_en` | 1 | `1` = CSR 操作数来自 5 位零扩展立即数 |
| `output` | `is_ecall` | 1 | `ecall` 指令标志 |
| `output` | `is_ebreak` | 1 | `ebreak` 指令标志 |
| `output` | `is_mret` | 1 | `mret` 指令标志 |
| `output` | `is_sys_inst` | 1 | CSR / `ecall` / `mret` 串行化标志 |
| `output` | `illegal_inst` | 1 | 非法/未实现指令标志 |

### 3.3 立即数生成器（`imm_gen.v`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `inst` | 32 | 32 位指令机器码 |
| `input` | `imm_type` | 3 | 立即数格式选择 |
| `output` | `imm_out` | 32 | 扩展后的 32 位立即数 |

### 3.4 通用寄存器堆（`regfile.v`）

> 32 × 32 位寄存器堆，`x0` 恒为 0；上升沿写入，内置 WB 同拍读写旁路（Write-First）。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 同步复位 |
| `input` | `raddr1` | 5 | 读端口 1 地址（`rs1`） |
| `input` | `raddr2` | 5 | 读端口 2 地址（`rs2`） |
| `output` | `rdata1` | 32 | 读端口 1 数据（`we && waddr == raddr1 && waddr != 0` 时直通 `wdata`） |
| `output` | `rdata2` | 32 | 读端口 2 数据（`we && waddr == raddr2 && waddr != 0` 时直通 `wdata`） |
| `input` | `we` | 1 | 写使能（受 `wb_inst_retire && wb_reg_write` 门控） |
| `input` | `waddr` | 5 | 写地址（`rd`） |
| `input` | `wdata` | 32 | 写数据（`wb_write_data`） |

### 3.5 全局冒险检测与控制单元（`hazard_unit.v`）

> 参数：`ENABLE_FORWARDING = 1`（须与 `forwarding_unit` 一致）。统一生成全部流水级的 `stall` 与 `flush` 控制信号。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `id_valid` | 1 | ID 阶段有效标志 |
| `input` | `id_rs1` | 5 | ID 阶段源寄存器 1 |
| `input` | `id_rs2` | 5 | ID 阶段源寄存器 2 |
| `input` | `id_uses_rs1` | 1 | ID 是否真正读取 `rs1` |
| `input` | `id_uses_rs2` | 1 | ID 是否真正读取 `rs2` |
| `input` | `id_mem_write` | 1 | ID 是否为 Store（用于 Load/MUL→Store `rs2` 免停顿例外） |
| `input` | `id_mem_read` | 1 | ID 是否为 Load（用于单端口结构冒险） |
| `input` | `id_is_sys_inst` | 1 | ID 是否为系统指令 |
| `input` | `ex_valid` | 1 | EX 阶段有效标志 |
| `input` | `ex_rd` | 5 | EX 阶段目标寄存器 |
| `input` | `ex_reg_write` | 1 | EX 是否写 GPR（无前递对照用） |
| `input` | `ex_mem_write` | 1 | EX 是否为 Store（单端口结构冒险） |
| `input` | `ex_mem_read` | 1 | EX 是否为 Load |
| `input` | `ex_is_mul` | 1 | EX 是否为四种流水乘法之一，与 Load 共用数据冒险检测 |
| `input` | `ex_is_sys_inst` | 1 | EX 是否为系统指令 |
| `input` | `ex_is_ecall` | 1 | EX 是否为 `ecall`（触发 `flush_mem`，不锁存进 EX/MEM） |
| `input` | `mem_valid` | 1 | MEM 阶段有效标志 |
| `input` | `mem_reg_write` | 1 | MEM 是否写 GPR（无前递对照用） |
| `input` | `mem_rd` | 5 | MEM 阶段目标寄存器 |
| `input` | `mem_is_sys_inst` | 1 | MEM 是否为系统指令 |
| `input` | `wb_valid` | 1 | WB 阶段有效标志（系统指令排空用） |
| `input` | `wb_is_sys_inst` | 1 | WB 是否为系统指令 |
| `input` | `ex_md_wait` | 1 | EX 除法或取余等待（含启动当拍） |
| `input` | `ex_redirect_en` | 1 | EX 确认控制流重定向 |
| `input` | `ex_stop` | 1 | EX 产生停机标记 |
| `input` | `stop_pending` | 1 | 停机标记正在向 WB 传递或已停机 |
| `output` | `stall_if` | 1 | 冻结 `PC` 寄存器 |
| `output` | `stall_id` | 1 | 冻结 IF/ID 寄存器 |
| `output` | `stall_ex` | 1 | 冻结 ID/EX 寄存器 |
| `output` | `flush_id` | 1 | 清空 IF/ID 寄存器 |
| `output` | `flush_ex` | 1 | 清空 ID/EX 寄存器 |
| `output` | `flush_mem` | 1 | 清空 EX/MEM 寄存器（覆盖 `stop_pending`、EX 除法等待与 `ecall`） |

### 3.6 数据前递控制单元（`forwarding_unit.v`）

> 参数：`ENABLE_FORWARDING = 1`。前递 MUX 位于 EX 操作数选择之前，使 ALU、分支结算、乘除法、CSR 与 Store 共享最新操作数。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `ex_rs1` | 5 | EX 阶段源寄存器 1 |
| `input` | `ex_rs2` | 5 | EX 阶段源寄存器 2 |
| `input` | `ex_valid` | 1 | EX 指令有效 |
| `input` | `ex_uses_rs1` | 1 | EX 真正读取 `rs1` |
| `input` | `ex_uses_rs2` | 1 | EX 真正读取 `rs2` |
| `input` | `mem_rs2` | 5 | MEM 阶段源寄存器 2（Store 写数据前递） |
| `input` | `mem_mem_write` | 1 | MEM 指令为 Store |
| `input` | `mem_valid` | 1 | EX/MEM 有效标志 |
| `input` | `mem_reg_write` | 1 | EX/MEM 写寄存器标志 |
| `input` | `mem_forward_valid` | 1 | MEM 前递数据就绪（Load 和乘法在 MEM 恒为 0） |
| `input` | `mem_rd` | 5 | EX/MEM 目标寄存器 |
| `input` | `wb_valid` | 1 | MEM/WB 有效标志 |
| `input` | `wb_reg_write` | 1 | MEM/WB 写寄存器标志 |
| `input` | `wb_rd` | 5 | MEM/WB 目标寄存器 |
| `output` | `fwd_a_sel` | 2 | EX 操作数 A 前递选择（`FWD_NONE / EXMEM / MEMWB`） |
| `output` | `fwd_b_sel` | 2 | EX 操作数 B 前递选择（`FWD_NONE / EXMEM / MEMWB`） |
| `output` | `fwd_mem_sel` | 1 | MEM Store 写数据前递：`0` = 原 `store_data`，`1` = `wb_write_data` |

## 4. 成员 B：模块端口

### 4.1 算术逻辑单元（`alu.v`）

> 纯组合整数算术与逻辑单元；条件分支比较由 `branch_resolve.v` 独立完成。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `src_a` | 32 | 操作数 A |
| `input` | `src_b` | 32 | 操作数 B |
| `input` | `alu_op` | 4 | ALU 运算控制码 |
| `output` | `alu_result` | 32 | 32 位计算结果 |

### 4.2 分支比较与控制流结算单元（`branch_resolve.v`）

> 统一完成 6 种条件分支比较、真实目标计算（含 `JALR` 清零 bit 0）、目标对齐检查与重定向生成。
> **防组合环约定**：`ex_actual_taken`、`ex_actual_target` 与 `ex_target_misaligned` 仅依赖 `ex_valid` 与指令/操作数，**严禁依赖 `ex_fire`**；`ex_bpu_update_en` 与 `ex_redirect_en` 由 `ex_fire` 门控。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `ex_valid` | 1 | EX 阶段指令有效标志 |
| `input` | `ex_fire` | 1 | 本拍 EX 正常结算使能（已排除 `ex_stop` 与 `ex_md_wait`） |
| `input` | `ex_pc` | 32 | EX 阶段当前指令 `PC` |
| `input` | `ex_pc_plus4` | 32 | EX 阶段当前指令 `PC + 4` |
| `input` | `ex_imm` | 32 | 符号扩展后的偏移立即数 |
| `input` | `ex_rs1_fwd` | 32 | 前递后的 `rs1` 值（供分支比较与 `jalr` 基址） |
| `input` | `ex_rs2_fwd` | 32 | 前递后的 `rs2` 值（供条件分支比较） |
| `input` | `ex_is_branch` | 1 | 条件分支指令标志 |
| `input` | `ex_branch_op` | 3 | 分支比较类型（`funct3`） |
| `input` | `ex_is_jal` | 1 | `jal` 指令标志 |
| `input` | `ex_is_jalr` | 1 | `jalr` 指令标志 |
| `input` | `ex_is_ecall` | 1 | `ecall` 指令标志 |
| `input` | `ex_is_mret` | 1 | `mret` 指令标志 |
| `input` | `csr_mtvec` | 32 | 来自 `csr_file` 的异常入口地址 |
| `input` | `csr_mepc` | 32 | 来自 `csr_file` 的异常返回地址 |
| `input` | `ex_pred_next_pc` | 32 | IF 阶段预测的下一条指令地址 |
| `output` | `ex_actual_taken` | 1 | 分支/跳转是否实际发生跳转（不依赖 `ex_fire`） |
| `output` | `ex_actual_target` | 32 | 候选跳转目标（条件分支未跳时仍输出 `PC+imm`；`JALR` 已清 bit 0；不依赖 `ex_fire`） |
| `output` | `ex_target_misaligned` | 1 | 有效控制流实际跳转时目标地址未 4 字节对齐（`IALIGN=32`；不依赖 `ex_fire`） |
| `output` | `ex_bpu_update_en` | 1 | `ex_fire && (ex_is_branch \|\| ex_is_jal \|\| ex_is_jalr)` |
| `output` | `ex_redirect_en` | 1 | `ex_fire` 时预测下一 PC 与真实下一 PC 不匹配，或执行 `ecall`/`mret` |
| `output` | `ex_redirect_pc` | 32 | 送往 `pc_bpu` 的正确下一条指令地址 |

### 4.3 M 扩展乘除法器（`mul_div.v`）

> 共用发射端口。乘法经 MEM 返回结果，除法经 EX 返回结果。详见第 2.3 节。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 同步复位 |
| `input` | `start` | 1 | 乘法发射或除法启动，在空闲状态接受请求 |
| `input` | `md_op` | 3 | 乘除法操作码（`MD_MUL ~ MD_REMU`） |
| `input` | `src_a` | 32 | 被乘数 / 被除数（前递后） |
| `input` | `src_b` | 32 | 乘数 / 除数（前递后） |
| `output` | `mul_valid` | 1 | 上拍发射的乘法有效，接到 `mem_mul_valid` |
| `output` | `mul_result` | 32 | 乘积的高字或低字，接到 `mem_mul_result` |
| `output` | `div_busy` | 1 | 仅在 Radix-4 迭代时拉高，快速返回时始终为 0 |
| `output` | `div_done` | 1 | 除法结果有效，解除 EX 阻塞 |
| `output` | `div_result` | 32 | 仅在 `div_done` 有效时采样，含除零和有符号溢出处理 |

### 4.4 访存对齐检查与字节对齐单元（`lsu_align.v`）

> 为避免单一模块在 EX/MEM 双例化时出现悬空端口，`lsu_align.v` 内包含两个纯组合子模块：EX 阶段使用 `lsu_addr_check` 检查自然对齐，MEM 阶段使用 `lsu_align` 生成写掩码/写数据并扩展读结果；顶层负责最终 DMEM 读/写使能门控。

#### 模块 A：EX 阶段地址对齐检查（`lsu_addr_check`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `addr_low2` | 2 | 访存地址最低 2 位（`addr[1:0]`） |
| `input` | `mem_read` | 1 | 读使能 |
| `input` | `mem_write` | 1 | 写使能 |
| `input` | `mem_width` | 3 | 访存宽度控制（`funct3`） |
| `output` | `misaligned_err` | 1 | 有效半字访问 `addr[0] != 0` 或字访问 `addr[1:0] != 0` |

#### 模块 B：MEM 阶段数据对齐与扩展（`lsu_align`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `addr_low2` | 2 | 访存地址最低 2 位（`addr[1:0]`） |
| `input` | `mem_write` | 1 | 写使能 |
| `input` | `mem_width` | 3 | 访存宽度与符号扩展控制（`funct3`） |
| `input` | `store_data_in` | 32 | 前递后的 Store 写数据（`rs2`） |
| `output` | `dmem_we` | 4 | 4 位字节写掩码（非 Store 时为 0，顶层再与有效/停机状态门控） |
| `output` | `dmem_wdata` | 32 | 按字节位置移位对齐后的 32 位写数据 |
| `input` | `dmem_rdata` | 32 | 从 DMEM 读回的 32 位原始整字 |
| `output` | `load_data_out` | 32 | 截取并完成符号/零扩展后的 32 位 Load 结果 |

### 4.5 特权状态寄存器模块（`csr_file.v`）

> 遵循 RISC-V 规范：`CSRRS`/`CSRRC` 在 `rs1 == 0`（或 `uimm == 0`）时仅读不写；**防组合环约定**：`csr_access_err` 仅由 `ex_valid` 门控，严禁依赖 `ex_fire`。

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 全局时钟 |
| `input` | `rst_n` | 1 | 同步复位 |
| `input` | `ex_valid` | 1 | EX 阶段指令有效标志（用于纯组合 `csr_access_err` 判定） |
| `input` | `ex_fire` | 1 | 本拍有效 CSR/`ecall`/`mret` 被接受执行（门控所有状态写入，确保单次更新） |
| `input` | `csr_addr` | 12 | CSR 访问地址 |
| `input` | `csr_op` | 2 | CSR 操作类型（`CSR_NOP / RW / RS / RC`） |
| `input` | `csr_re_mask` | 1 | `CSRRW(I)` 且 `rd == x0` 时为 0，其余 CSR 指令为 1 |
| `input` | `csr_we_mask` | 1 | 实际写使能（`CSR_RW` 为 1；`CSR_RS/RC` 仅当 `rs1/uimm != 0` 时为 1） |
| `input` | `csr_wdata` | 32 | CSR 写入操作数（`rs1_fwd` 或 5 位零扩展立即数） |
| `output` | `csr_rdata` | 32 | 读出的 CSR 旧值（读掩码为 0 或非法地址返回 0） |
| `output` | `csr_access_err` | 1 | 访问未实现 CSR 或写只读 CSR；纯组合输出，仅受 `ex_valid` 门控 |
| `input` | `is_ecall` | 1 | EX 阶段触发 `ecall` |
| `input` | `is_mret` | 1 | EX 阶段执行 `mret` |
| `input` | `ex_pc` | 32 | 当前 `ecall` 指令的 `PC` |
| `input` | `wb_inst_retire` | 1 | WB 阶段正常指令退休（驱动 `minstret + 1`） |
| `input` | `halt` | 1 | 已停机，冻结 `mcycle` 与 `minstret` |
| `output` | `mtvec_out` | 32 | 直连 `branch_resolve`，供 `ecall` 跳转 |
| `output` | `mepc_out` | 32 | 直连 `branch_resolve`，供 `mret` 返回 |

### 4.6 控制流与 BPU 补充约定

`branch_resolve` 直接使用前递后的 `ex_rs1_fwd` 与 `ex_rs2_fwd` 完成条件比较，与 ALU 输入选择解耦。普通指令真实下一 PC：实际跳转时为 `ex_actual_target`，否则为 `ex_pc_plus4`；`ECALL`/`MRET` 始终重定向。BTB/BHT 复位为 invalid / 弱不跳，采用直接映射、完整 tag、索引取 `PC[2 +: log2(entries)]`（64 项）。BHT 对条件分支采用 2-bit 饱和计数，无条件跳转按 `taken = 1` 更新；P0 静态模式始终预测 `PC + 4`。

## 5. 成员 C：数据汇聚与段间寄存器

本节保留原始寄存器端口名。顶层连线使用当前流水级前缀，例如 `id_ex_pc` 接 `ex_pc`，`ex_mem_mem_read` 接 `mem_load`，`mem_wb_wb_sel` 接 `wb_sel`。控制字段分组和层次路径见 [RTL 阅读指南](../rtl/README.md)。

### 5.1 数据汇聚

- `mem_forward_valid = mem_valid && mem_reg_write && !mem_load && !mem_mul_valid`，按 `ex_mem_wb_sel` 选择 ALU、商或余数、PC+4 或 CSR 旧值。Load 和乘法统一在 WB 前递。停机标记在 EX/MEM 已清除写使能。
- `wb_write_data` 按 `mem_wb_wb_sel` 选择 ALU/M、扩展后的 Load、PC+4 或 CSR 旧值，送往寄存器堆、EX 前递 MUX 与 MEM Store 数据前递 MUX。
- EX 阶段先完成 `rs1`/`rs2` 前递，再进入 ALU `src_a`/`src_b` 选择；Store 原始写数据取前递后的 `rs2`（非 ALU `src_b`）。

### 5.2 段间寄存器（`pipe_regs.v`）

`pipe_regs.v` 定义四个独立模块：`if_id_reg`、`id_ex_reg`、`ex_mem_reg`、`mem_wb_reg`。上游输入端口统一命名 `in_<field>`，输出保留完整段前缀。复位/冲刷时全部字段清零（`if_id_inst` 置为 `INST_NOP`），`valid` 清零。停机标记沿 EX/MEM → MEM/WB 传递时保持 `valid = 1` 但清零写使能。`mem_wb_reg` 的 `in_valid` 在 `cpu_top` 中以 `!halt` 门控，确保停机后不再流入新指令。

#### `if_id_reg` — 129 bits

| 字段 | 位宽 |
|---|---:|
| `if_id_valid` | 1 |
| `if_id_pc` | 32 |
| `if_id_pc_plus4` | 32 |
| `if_id_inst` | 32 |
| `if_id_pred_next_pc` | 32 |

#### `id_ex_reg` — 254 bits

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

#### `ex_mem_reg` — 183 bits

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

#### `mem_wb_reg` — 173 bits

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

## 6. 存储器与 CPU 顶层

### 6.1 单端口同步 BRAM 时序

IMEM 与 DMEM 均采用单时钟、同步读、边沿锁存地址、下一拍输出读数据、禁用时输出保持、无额外输出寄存器的 BRAM 语义。仿真模型与 FPGA BRAM 包装器严格保持一致。

- **IMEM**：复位令 `pc = RESET_PC`、`if_valid = 0`；复位释放后首个边沿发出 `RESET_PC` 读请求（不提前 `+4`），该边沿后 `pc` 与 `imem_rdata` 对齐且 `if_valid = 1`。正常时 `pc_next = if_pred_next_pc`、`imem_en = 1`；`stall_if` 时 `imem_en = 0`、PC 与 BRAM 输出保持。EX 重定向优先于 `stall_if`，同拍发出目标读请求并冲刷 IF/ID 与 ID/EX。`stop_fetch` 时禁止读请求。
- **DMEM**：Load 地址与读使能在有效 EX 完成边沿发往 RAM，下一拍 MEM 阶段 `dmem_rdata` 经 `lsu_align` 扩展后送入 MEM/WB。Store 在有效 MEM 阶段生成字节掩码与对齐数据，在 MEM 结束边沿写入一次。相邻 `Store -> Load` 由 `hazard_unit` 提前插入 1 拍气泡错开，避免读写冲突。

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

> `req`/`write` 发生在对应周期末尾的上升沿，`data` 在该周期内有效。EX Load 请求条件：`ex_fire && ex_mem_read`；MEM Store 请求条件：`rst_n && mem_valid && mem_store`（`mem_stage` 内部信号，顶层传入的 `mem_valid` 已门控 `!halt`）。顶层满足互斥断言 `!(dmem_re && |dmem_we)`，`dmem_en = dmem_re || (|dmem_we)`。

存储器对外统一使用小端字节地址，IMEM 按相对 `RESET_PC` 的地址位 `[12:2]`、DMEM 按地址位 `[13:2]` 索引（byte lane 0 对应最低字节），半字/字须自然对齐。MMIO 外设遵循与 BRAM 相同的固定 1 拍读、边沿写时序。

### 6.2 CPU 核心顶层（`cpu_top.v`）

| 方向 | 信号名 | 位宽 | 功能描述 |
| :--- | :--- | :---: | :--- |
| `input` | `clk` | 1 | 系统主时钟 |
| `input` | `rst_n` | 1 | 同步低有效复位 |
| `output` | `imem_addr` | 32 | IMEM 读地址（直连 `pc_next`） |
| `output` | `imem_en` | 1 | 来自 `pc_bpu` 的实际读使能 |
| `input` | `imem_rdata` | 32 | IMEM 读出的 32 位指令 |
| `output` | `dmem_addr` | 32 | Load 时为 EX 字节地址，Store 时为 MEM 字节地址 |
| `output` | `dmem_st_addr` | 32 | EX/MEM 寄存的 `mem_alu_result`，只在写周期用于区域译码，此时须等于 `dmem_addr` |
| `output` | `dmem_en` | 1 | DMEM / MMIO 总片选使能 |
| `output` | `dmem_re` | 1 | DMEM / MMIO 读使能 |
| `output` | `dmem_we` | 4 | 4 位字节写掩码 |
| `output` | `dmem_wdata` | 32 | 32 位对齐写入数据 |
| `input` | `dmem_rdata` | 32 | 32 位读回数据 |
| `output` | `halt` | 1 | 停机标志（到达 WB 后锁存至复位） |
| `output` | `halt_reason` | 3 | 停机原因（`STOP_*` 编码） |
| `output` | `halt_pc` | 32 | 触发停机的指令 `PC` |
| `output` | `debug_wb_valid` | 1 | 普通指令退休脉冲（不含 `ecall` 与停机标记） |
| `output` | `debug_wb_pc` | 32 | WB 退休指令 `PC` |
| `output` | `debug_wb_rf_we` | 1 | WB 阶段 GPR 实际写使能 |
| `output` | `debug_wb_rf_wnum` | 5 | WB 写入寄存器编号 |
| `output` | `debug_wb_rf_wdata` | 32 | WB 写入寄存器数据 |
| `output` | `debug_trap_valid` | 1 | `ecall` 异常脉冲（EX 阶段，P2） |
| `output` | `debug_trap_pc` | 32 | 触发 `ecall` 的 `PC` |
| `output` | `debug_trap_cause` | 32 | 异常原因编码（`ecall` 为 11） |

`debug_wb_*` 在 WB 提交边沿采样，`debug_trap_*` 在 EX trap 边沿采样；整核 TB 同时监视 `dmem_en`/`dmem_we`/`dmem_addr`/`dmem_wdata` 以校验 Store 行为。

### 6.3 SoC 与板级展示接口（`soc_top.v`，P0）

板级目标为 Basys3，约束见 [`fpga/constraints/basys3.xdc`](../fpga/constraints/basys3.xdc)，综合顶层为 `soc_top`。100 MHz 输入时钟，BTNC 接高有效 `rst`，同步后转换为 CPU 内部低有效 `rst_n`；四个方向键依次为 `btn[0]`（上）、`btn[1]`（下）、`btn[2]`（左）、`btn[3]`（右）。保留 16 位 SW、16 位 LED、7 位段选及 4 位位选；`dp` 固定高电平关闭小数点。BUTTON 低 4 位有效，高位补零。IMEM 为 8 KiB，DMEM 为 16 KiB。`IMEM_FILE` 和 `DMEM_FILE` 分别指定 ROM 和 RAM 的初始化文件。默认演示只加载 ROM，RAM 参数为空串时不保证初值。`CLK_HZ` 用于保持按键消抖和数码管刷新时间。可选板级顶层 `basys3_top` 使用相同板级端口，由 100 MHz 生成 50 MHz。

**写译码与读返回**。MMIO 的 `wr_addr[31:0]` 接 `dmem_st_addr`，输出 `hit` 表示写地址命中，在 SoC 顶层留空。RAM 写掩码由 `ram_hit_st` 门控。读选择使用 `dmem_addr`，在 `dmem_re` 时锁存 `ram_read_q` 与 `io_read_q`，下一拍选出数据。未映射地址读零、写忽略。

| 字节地址 | 寄存器 | 访问 | 说明 |
|---|---|---|---|
| `0x4000_0000` | `SWITCH` | RO | 拨码开关状态，零扩展为 32 位 |
| `0x4000_0004` | `BUTTON` | RO | 同步消抖后的按键电平，零扩展为 32 位 |
| `0x4000_0008` | `LED` | RW | 低位驱动板载 LED |
| `0x4000_000C` | `SEG` | RW | 低 16 位按四位十六进制驱动七段数码管 |

外设采用单系统时钟配合 clock enable 进行消抖与数码管扫描；外部输入须经同步器。MMIO 读响应与 BRAM 同为固定 1 拍延迟，读源选择信号需锁存 1 拍与数据对齐；LED/SEG 按字节写掩码更新，复位清零。

<a id="uart-boot-interface"></a>

### 6.4 UART 与 Boot 接口增量

[basys3_top](../fpga/basys3_top.v) 将 `uart_rx`、`uart_tx` 和 `ENABLE_UART_BOOT` 接到 `soc_top`。两个 50 MHz 配置都开启完整前递，`cpu_top` 不增加串口或中断端口。

| 板级配置 | `ENABLE_UART_BOOT` | `RESET_PC` | `ENABLE_CSR` | `ENABLE_M` | `BPU_MODE` |
|---|---:|---|---:|---:|---:|
| 固定镜像 | 0 | `32'h0000_0000` | 0 | 0 | 0 |
| 定义 `UART_BOOT` | 1 | `32'h0001_0000` | 1 | 1 | 2 |

`ENABLE_M` 和 `BPU_MODE` 由 `UART_BOOT` 宏决定。仅手动覆盖 `ENABLE_UART_BOOT` 参数不能打开这两项。固定模式保留串口引脚的 XDC 约束，忽略 RX，TX 保持高电平。

| 边界 | 生产者与消费者 | 每拍约定 |
|---|---|---|
| 取指 | `imem_en`、`imem_addr` → 取指译码 → `imem_rdata` | 请求有效才锁存来源，按整段地址区分 ROM、IMEM、无效。停顿保持，重定向按新地址取指 |
| 加载 | `dmem_re`、`dmem_addr` → RAM/GPIO/UART/控制寄存器 | 读源选择与响应同拍寄存，下一拍给 MEM。有效读 RXDATA 时只弹出一次，返回弹出前的队头 |
| 存储 | `dmem_en`、`dmem_we[3:0]`、`dmem_st_addr`、`dmem_wdata` | 使用 EX/MEM 寄存地址。各目标写选互斥，禁止按并行的 EX 地址触发写副作用 |
| UART 接收 | 同步 RX → 接收器 → RX FIFO | 有效字节脉冲和 8 位数据同时有效一拍。停止位错误时只报告错误 |
| UART 发送 | TX FIFO → 发送器 | 空闲且有数据时取一个字节。FIFO 空且停止位结束后才报告完全空闲 |
| 复位 | BTNC、时钟锁定、`BOOT_CTRL` → SoC | 时钟未锁定时保持复位。软件请求等待 TX 排空，硬件复位可立即中止本次传输 |

新增 MMIO 为 `0x4000_0010` 至 `0x4000_0023`，与 GPIO 原有 16 B 单独译码。IMEM 写窗口始于 `0x1000_0000`。位定义、访问宽度、FIFO 同拍事件和写锁语义以 [UartBoot.md](UartBoot.md) 为准。系统调用号与帧偏移只在 [Kernel.md](Kernel.md) 维护。

联调断言应覆盖 `dmem_re` 与写掩码互斥、IMEM 读写互斥、写锁仅复位清零、接收出队数与非空有效读取数相等、复位期间无有效写事务。Boot 交接后，系统指令区在复位前保持只读。独立应用区仍可在加载状态下写入，校验失败的镜像不得执行，见第 6.5 节。

<a id="live-interface"></a>

### 6.5 TinyOS Live 的增量接口

启用 UART Boot 时，系统指令窗口扩至 `0x10000000..0x10003FFF`。Boot 交接后该窗口永久锁定至下次复位。下表补充 `soc_top` 的独立应用区译码。CPU 流水线和板级端口保持原接口。

| 路径 | 命中条件 | 行为 |
| --- | --- | --- |
| 控制字 `0x40000024` | 系统已接管、对齐的 32 位整字写 | 写 0 关闭，写 1 开放加载，仅在加载状态下写 2 才允许取指。复位默认关闭。 |
| 写窗 `0x10004000..0x10004FFF` | 加载状态、`dmem_en`、`dmem_we=1111`、字对齐 | 写入 1024×32 bit 指令 RAM，地址取自 `dmem_st_addr`。 |
| PC `0x4000..0x4FFF` | 执行状态、`imem_en`、字对齐 | 选通独立 RAM 同步读结果。停顿时保持选择。 |

程序接收时关闭取指，执行时关闭写窗。软件在 CRC 通过后切换到执行状态。硬件负责状态互斥，CRC、长度及运行中拒绝覆盖由 TinyOS 检查。M 态下该机制不提供进程间权限隔离。参见[协议和内存布局](LiveC.md#protocol)及[引脚级监视器](../tests/system/uart_system.cpp)。

## 7. 历史接口修订与验收项

v2.3 相较 v2.2 有四处调整。
- `hazard_unit` 新增 `ex_is_ecall`，统一接管 `flush_mem`，不再在 `cpu_top` 中拆分冲刷逻辑。
- 条件分支比较由 `alu` 移至 `branch_resolve`，`alu` 仅保留纯算术逻辑功能，同时 `branch_resolve` 新增 `ex_target_misaligned` 并明确与 `ex_fire` 的防环隔离。
- `lsu_align.v` 拆分为 `lsu_addr_check`（EX）与 `lsu_align`（MEM）两个独立模块，消除端口悬空。
- `csr_file` 与 `mem_wb_reg` 补充防组合环与 `halt` 门控约定。

| M0 确认项 | 负责人 | 验收标准 |
|---|---|---|
| 接口端口与 Verilog 声明 | A / B / C | 全员评审通过，空壳编译零告警 |
| IMEM/DMEM 同步时序、首拍与冲突气泡 | A / C | 仿真波形与 FPGA RAM 模型一致 |
| BPU 表容量、tag 与更新策略 | A | 确定参数并完成冲突用例设计 |
| M 延迟策略、CSR 清单与停机/trap 语义 | B / C | 确认边界行为与测试判据 |
| SoC 地址映射、容量、板卡与工具链 | C | 链接脚本、镜像格式与板级约束对齐 |
