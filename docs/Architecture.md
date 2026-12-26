# Architecture — CPU 架构设计

> 三人协作数字逻辑课程项目。本文阐述架构目标与微架构设计取舍；具体信号、位宽与周期契约以 [Interface.md](Interface.md) 为准。

> 第 1–3.6 节描述原核心与裸机配置。课程新增的[串口引导与协作式系统](System.md)复用这颗核心，板级组合见第 3.7 节，[实测](BoardResults.md)单列。

## 1. 项目目标与边界

从零设计一个可综合、顺序发射/顺序完成的 32 位 RISC-V 五级流水线处理器，并配套最小 SoC 用于自动化仿真与 FPGA 上板展示。目标指令集为 RV32IM_Zicsr，特权功能限定在教学级 Minimal M-Mode 子集。

| 层级 | 功能范围 | 阶段目标 |
|---|---|---|
| **P0** | RV32I 基础整数通路、五级流水线、完整前递、Load-Use 与单端口结构冒险、静态不跳转、同步存储、MMIO、整核验证与 FPGA 展示 | 独立满足课程交付与现场验收 |
| **P1** | RV32M 全部 8 条乘除指令、BTB + 2-bit BHT、性能计数、静/动态分支预测对比 | 进阶微架构与复杂演示程序 |
| **P2（可选）** | Zicsr 六条 CSR 指令、最小机器模式 `ECALL`/`MRET`、参考模型比对（DiffTest）；可选 1-bit BHT 与无前递对照 | 锦上添花，不阻塞 P0/P1 交付 |

**指令集边界**：P0 覆盖 RV32I 整数 ALU、移位、比较、`LUI`/`AUIPC`、六种条件分支、`JAL`/`JALR` 以及字节/半字/字访存。在固定延迟、顺序内存模型下，`FENCE` 作为无副作用的顺序指令处理；`EBREAK` 约定为测试停机信号；`ECALL` 在 P2 实现。本设计不包含 `FENCE.I`（Zifencei）、压缩指令（C 扩展）、原子指令（A 扩展）、外部中断、多特权级、MMU、Cache、乱序执行及自修改代码；非法编码与非对齐访存统一走故障停机路径。

## 2. 顶层架构

```mermaid
flowchart LR
    IMEM[同步 IMEM] --> IF[IF: PC/BPU]
    IF --> R1[[IF/ID]] --> ID[ID: Decode/Imm/RegFile]
    ID --> R2[[ID/EX]] --> EX[EX: ALU/M/Branch/CSR]
    EX --> R3[[EX/MEM]] --> MEM[MEM: LSU/Store/MUL]
    MEM --> R4[[MEM/WB]] --> WB[WB: 写回/退休]
    IF --> IMEM
    EX -->|重定向/预测更新| IF
    WB -->|写回| ID
    MEM -->|已就绪结果前递| EX
    WB -->|写回前递| EX
    WB -->|Store 数据前递| MEM
    EX -->|Load 请求| DMEM[同步 DMEM/MMIO]
    MEM -->|Store 写入| DMEM
    DMEM -->|Load 数据| MEM
    H[Hazard 控制] -. stall / flush .-> IF
    H -. stall / flush .-> R1
    H -. stall / flush .-> R2
    H -. bubble .-> R3
```

系统采用单时钟上升沿触发、低有效同步复位。PC 与全部 32 个通用寄存器均为 32 位，其中 `x0` 恒为零。四组段间寄存器随指令携带数据、控制信号与独立 `valid` 位，用以区分真实指令与流水线气泡。

| 流水级 | 主要职责 | 对应模块 |
|---|---|---|
| **IF** | 同步取指、PC 更新、预测下一 PC | `pc_bpu.v`、IMEM |
| **ID** | 指令译码、立即数拼接、寄存器读取、冒险检测 | `id_stage.v`、`decoder.v`、`imm_gen.v`、`regfile.v`、`hazard_unit.v` |
| **EX** | 操作数前递选择、乘法发射、ALU/分支/除法/CSR 执行、提前发出 Load 请求与对齐检查 | `ex_stage.v`、`forwarding_unit.v`、`alu.v`、`branch_resolve.v`、`mul_div.v`、`lsu_addr_check`、`csr_file.v` |
| **MEM** | 乘法计算、Load 对齐与扩展、Store 写入与数据前递 | `mul_div.v`、`mem_stage.v`、`lsu_align.v`、DMEM/MMIO |
| **WB** | 写回数据选择、GPR 提交、指令退休与停机状态锁存 | `wb_stage.v`、`stop_control.v`、`regfile.v` |

`pipe_regs.v` 与 `cpu_top.v` 由成员 C 负责顶层连线，详细分工见 [Development.md](Development.md)。

## 3. 关键微架构设计

### 3.1 流水线与数据冒险

数据通路提供三类前递：EX/MEM → EX、MEM/WB → EX，以及 MEM/WB → MEM（专用于 Store 写数据）；寄存器堆同时内置 WB 同拍读写旁路。EX/MEM 可前递 ALU 结果、商和余数、PC+4 与 CSR 旧值。Load 和乘法在 WB 前递，紧邻的 EX 消费者需等待 1 拍。若只有 Store 写数据依赖，直接使用 WB → MEM 前递。译码器显式输出 `uses_rs1`/`uses_rs2`，避免 I/U/J 型指令因立即数字段误触发停顿。

完整前递是所有交付版本的标配；无前递模式仅作为可选对照实验，若实施需在 `hazard_unit` 中补全 RAW 停顿逻辑。

### 3.2 控制冒险与分支预测

P0 采用静态不跳转（predict-not-taken）；P1 升级为直接映射 BTB + 2-bit 饱和计数器 BHT（64 项）。`BPU_MODE` 在编译或综合时确定。Basys3 固定镜像使用静态不跳转（0），TinyOS 串口位流使用 2-bit BHT（2）。运行时不能通过按键切换。

EX 阶段将 `branch_resolve` 算出的真实下一 PC 与 IF 携带的预测下一 PC 比对，失配则触发重定向并冲刷年轻指令。`JALR` 按规范清零目标地址 bit 0；由于未实现 C 扩展，所有实际跳转目标仍须 4 字节对齐。

### 3.3 流水乘法与迭代除法（RV32M）

四种乘法共用一个 33×33 位有符号乘法器。EX 接受前递后的操作数，按指令选择符号或零扩展。MEM 计算乘积，选择低 32 位或第 63 至 32 位，写入 MEM/WB。乘法沿普通指令的 PC、rd 和写回使能顺序退休，沿用单写端口。乘积不进入 MEM → EX 组合前递通路。

| 周期 | EX | MEM | WB |
|---|---|---|---|
| T | `mul x5,x1,x2` | — | — |
| T+1 | `mul x6,x3,x4` | 计算 x5 | — |
| T+2 | `add x7,x5,x1` | 计算 x6 | 写 x5，前递到 EX |
| T+3 | 下一条指令 | x7 | 写 x6 |

当开启前递时，独立乘法启动间隔为 1 拍。若第二条直接读取 x5，就在 T+1 插入一个 EX 气泡。可运行 [tb_mul_pipeline](../tb/core/tb_mul_pipeline.v) 检查独立吞吐、相邻依赖和顺序退休。

`DIV`、`DIVU`、`REM`、`REMU` 共用一个阻塞式 Radix-4 除法器。启动时按指令的有符号性取得幅值 N 和 D，预先寄存 3D。迭代时把下两位被除数并入余数 R，得到 `T = 4R + 下一对位`。由于 `0 ≤ R < D`，有 `T < 4D`。三路并行试减 D、2D 和 3D，选出不超过 T 的最大倍数。对应的倍数 0、1、2 或 3 就是本拍的两位商，差值作为下一拍的余数。

启动时跳过 N 的前导零字节，每个字节节省 4 拍。下表按从上到下首次匹配的条件计时。EX 占用包含启动、迭代和交付，`stall_md` 只计启动和迭代。乘法相关气泡计入 `stall_raw`。

| 条件 | 迭代拍数 | EX 占用（拍） | `stall_md`（拍） |
|---|---:|---:|---:|
| D 为 0 或 1，或 N < D | 0 | 2 | 1 |
| N ≤ 255 | 4 | 6 | 5 |
| N ≤ 65,535 | 8 | 10 | 9 |
| N ≤ 16,777,215 | 12 | 14 | 13 |
| 其余 | 16 | 18 | 17 |

有符号除法向零截断，余数符号随被除数。除零返回全 1 商和原被除数作余数。`INT_MIN / -1` 返回 `INT_MIN`，余数为零。

### 3.4 存储器与 SoC

采用 Harvard 结构，指令存储器（IMEM）与数据存储器（DMEM）分离，DMEM 为单逻辑端口，统一使用固定 1 拍延迟的同步读 BRAM 语义：

- **IMEM**：采用地址前移（`pc_next` 直连 IMEM 地址端），确保 `pc`、读出指令与预测元数据严格对齐。
- **DMEM**：Load 在 EX 阶段发出读请求，MEM 阶段接收整字并做字节截取/扩展；Store 在 MEM 阶段写入。当较老 Store 处于 EX、较新 Load 处于 ID 时，`hazard_unit` 提前插入 1 拍气泡，彻底规避单端口读写冲突，无需依赖 FPGA 的 read-during-write 特性。

IMEM 使用 2048 × 32 位同步 ROM，DMEM 使用 4096 × 32 位单端口 RAM。Load 请求地址由独立加法器计算。Store 写译码取 EX/MEM 寄存的地址，避免在写使能路径重复经过 EX。上电初始化和链接地址见 [Programs.md](Programs.md)。当前结构、实例路径和示例程序见 [RTL 阅读指南](../rtl/README.md)。

### 3.5 FPGA 上板与可视化展示（P0）

为满足现场演示需求，最小 SoC 规划包含拨码开关、消抖按键、LED 与七段数码管外设。CPU 通过标准 Load/Store 访问 MMIO 寄存器，所有运算均在 CPU 内完成。基础演示可运行 RV32I 算术或数组排序程序，P1 完成后可扩展至乘除运算、矩阵计算或性能统计展示。

### 3.6 CSR、异常与停机（P2；故障停机与 EBREAK 属 P0）

Minimal M-Mode 支持核心机器模式 CSR（`mstatus`、`mtvec`、`mepc`、`mcause`、`mhartid`、`mcycle`/`minstret`）。系统指令（CSR/`ECALL`/`MRET`）采用排空串行化策略：进入 EX 前等待较老指令全部离开流水线，执行期间阻塞年轻指令进入 EX。

- `ECALL` 更新异常状态并跳转至 `mtvec`，输出独立 trap 事件，不计入指令退休；`MRET` 恢复 `mstatus` 并返回 `mepc`。
- `EBREAK` 与硬件故障（非法指令、非对齐访存/跳转、非法 CSR 访问）统一在 EX 生成停机标记、阻断年轻指令，传递至 WB 后置位 sticky `halt` 并记录停机原因与 PC。

### 3.7 串口启动与多任务（系统设计）

系统版只改变 SoC 存储器和外设连接以及核心参数。保留五级流水线、单端口数据访存、Load 一拍响应和既有停机语义。总线没有等待信号，低速 UART 用 FIFO 吸收收发速率差。[TinyOS 串口位流](../fpga/basys3_top.v)运行在 50 MHz，启用完整前递、硬件乘除法、2 位动态分支预测和 CSR。内核与任务均在机器特权级（M 态）运行。

1. **下载期**。CPU 在独立 Boot ROM 中执行。Store 经地址窗口写入可写 IMEM，高半区 DMEM 接收数据镜像。低半区存放 Boot 自己的常量、变量和栈。
2. **交接期**。Boot 验证长度和 CRC 后锁定写窗口，发送确认并跳转到 0。硬件使 IMEM 写入与取指互斥。该约定只适用于本平台的装载期，不增加运行期自修改代码或 Zifencei 支持。
3. **运行期**。直接模式 `mtvec` 指向内核的陷阱入口。任务用 `ECALL` 请求服务，软件根据调用决定恢复哪一份寄存器和 PC，`MRET` 完成返回。空闲时轮询 `mcycle` 与串口，没有异步时间片中断。

完整[启动协议](UartBoot.md)、[任务切换](Kernel.md)和[系统测试](SystemValidation.md)分别维护。程序改变后需重做功能验证，硬件与 Boot 初始化内容改变时还要重做板级实现。

## 4. 验证与性能评估

正确性优先于性能。所有微架构配置需通过相同的指令集与裸机程序回归，核对 PC、GPR、内存写入及异常/停机行为。

核心性能对比聚焦**完整前递下的静态不跳转 vs. BTB + 2-bit BHT**，评估指标包括：总周期、退休指令数、CPI、分支预测准确率、重定向次数、分类冒险停顿周期，以及 FPGA 资源占用（LUT/FF/DSP/BRAM）与时序（WNS/实际主频）。统计口径与实验矩阵见 [Development.md](Development.md)。

<a id="timing"></a>

### 4.1 100 MHz 时序演进

[Timing.md](Timing.md) 记录了访存路径优化。默认 RV32I 配置在 `eb2abef` 实现后 WNS 为 +0.406 ns，建立时间违例为 0 / 4,838。该次优化的直接基线是 −3.320 ns（544 / 4,848）。这两组数据与下面更早的流水线重构版本分开统计。新镜像和新配置各自重新布局布线。

#### 历史基线：流水线重构后

以下是 [bf93ef9](https://github.com/sjy0630/risc-cpu/commit/bf93ef9f7001dfced323643daa59586eb1764345) 的 Basys3 布线后结果。使用 Vivado 2019.1，开启前递、静态不跳转、关闭 M 和 CSR。两种顶层使用同一份板级输入时钟约束。50 MHz 版本在芯片内部用 MMCM 分频。

| 顶层 | 周期 | 建立时间违例端点 / 总端点 | WNS | TNS | 保持时间违例端点 | WHS |
|---|---:|---:|---:|---:|---:|---:|
| `soc_top` | 10 ns | 792 / 4,964 | −4.535 ns | −2,317.570 ns | 0 | +0.088 ns |
| `basys3_top` | 20 ns | 0 / 4,964 | +2.032 ns | 0 ns | 0 | +0.135 ns |

100 MHz 的最慢路径从 `u_cpu/u_ex/u_ex_mem/ex_mem_stop_reason_reg[2]` 出发，终点是 `u_imem/mem_reg_2/ADDRBWRADDR[6]`。读 RTL 时可按以下顺序追踪同一周期内的组合逻辑。

1. [MEM](../rtl/mem_stage/mem_stage.v) 判断前一条指令的结果是否可前递，停机标记参与判断。
2. [前递单元](../rtl/control/forwarding_unit.v) 给出选择信号，[EX](../rtl/ex_stage/ex_stage.v) 选出分支比较的操作数。
3. [分支单元](../rtl/ex_stage/branch_resolve.v) 判断是否跳转，比较真实下一 PC 与预测地址，产生重定向。
4. [取指单元](../rtl/if_stage/pc_bpu.v) 选择下一 PC，同步 IMEM 必须在下一个上升沿前收到稳定的地址。

这条路径有 19 级逻辑，数据路径延迟 13.955 ns，其中逻辑 3.911 ns，布线 10.044 ns。再计入 BRAM 建立时间 0.566 ns、时钟不确定度 0.035 ns 和时钟偏斜 +0.021 ns，余量为 `10 + 0.021 − 0.035 − 0.566 − 13.955 = −4.535 ns`。

违例端点按接收端统计，多条路径可以共享前段逻辑。TNS 累加各违例端点的最差负余量，不能当作一条指令的延迟。两次实现分别布局布线，不能直接给原来的 WNS 加上 10 ns 来预测新结果。

复核时在 Vivado 中打开已布线的设计，在 Tcl Console 执行以下命令。第一条汇总所有端点，第二条列出最慢的 20 条建立时间路径。

```tcl
report_timing_summary
report_timing -delay_type max -max_paths 20 -nworst 1
```

## 5. 参考资料

- [RISC-V Unprivileged ISA](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
- [RISC-V Zicsr 规范](https://docs.riscv.org/reference/isa/unpriv/zicsr.html)
- [RISC-V Privileged ISA](https://docs.riscv.org/reference/isa/priv/priv-index.html)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
- [AMD 7 Series BRAM SDP Macro（UG953）](https://docs.amd.com/r/2021.1-English/ug953-vivado-7series-libraries/BRAM_SDP_MACRO)
