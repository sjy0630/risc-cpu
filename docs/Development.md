# 项目分工与开发记录

下文保留开发阶段的职责划分和里程碑，实际覆盖范围见[测试与验证](SystemValidation.md)及[实板记录](BoardResults.md#live-v15)。

## 1. 团队分工

| 成员 | 负责方向 | 核心模块与交付物 | 单元测试职责 |
|---|---|---|---|
| **A** | 前端与流水线控制 | `pc_bpu.v`、`decoder.v`、`imm_gen.v`、`regfile.v`、`hazard_unit.v`、`forwarding_unit.v` | 译码真值表、立即数、GPR、BTB/BHT、前递、Load-Use/结构冒险、Stall/Flush |
| **B** | 后端执行与特权状态 | `alu.v`、`branch_resolve.v`、`mul_div.v`、`lsu_align.v`、`csr_file.v` | ALU、分支比较与重定向、乘除边界、LSU 对齐扩展、CSR 与异常语义 |
| **C** | 顶层集成与系统验证 | `riscv_defines.vh`、`pipe_regs.v`、`cpu_top.v`、`soc_top.v`、BRAM/MMIO、`tb_top.v`、构建与回归脚本 | 顶层集成、存储时序、整核回归、参考模型适配、FPGA 综合上板、性能统计 |

### 跨模块联调配合

| 联调事项 | 主责 | 配合 |
|---|---|---|
| PC 与同步 BRAM 首拍、Stall/Redirect 对齐 | A | C |
| Load-Use、前递与单端口结构冲突 | A | B / C |
| M 扩展握手与流水线冻结/释放 | B | A / C |
| CSR 串行化、停机与异常事件 | B | A / C |
| WB 数据汇聚、段间寄存器与调试接口 | C | A / B |
| 整核失败定位与修复 | 对应模块负责人 | C 提供最小复现 |

## 2. 开发里程碑（M0–M4）

M1 仅要求 P0 基础模块通过测试，M 扩展与 CSR 不作为整核启动的前置依赖；每次合并至 `main` 均需保持既有回归通过。

| 里程碑 | 建议日期 | 成员 A | 成员 B | 成员 C | 退出标准 |
|---|---|---|---|---|---|
| **M0 接口与存储验证** | 12/05 | 确认取指/冒险时序与 BPU 参数 | 确认执行/访存/握手/CSR 语义 | 完善空壳、RAM TB、工具链与地址映射 | 接口冻结；同步 RAM 波形无误；最小汇编可编译并载入仿真 |
| **M1 基础模块** | 12/10 | 静态 PC、Decoder、ImmGen、RegFile、Hazard、Forwarding | ALU、Branch、LSU（可提前启动定向用例/M 扩展） | 四组段间寄存器、最小顶层、单测/整核脚本 | P0 单元测试全部通过；整核框架可编译 |
| **M2 RV32I 整核与上板（P0）** | 12/14–12/16 | Load-Use、分支冲刷、完整前递联调 | ALU/Branch/LSU 回归修复 | 整核回归、MMIO、FPGA 综合实现与上板 | 算术/访存/循环/函数调用/冒险测试通过；板级演示可运行 |
| **M3 M 扩展与动态预测（P1）** | 12/20 | BTB + 2-bit BHT 与预测统计 | M 扩展单元与边界测试 | 集成 M/BPU；运行适配后的 `rv32ui`/`rv32um`；性能对比 | M 与预测测试通过；P0 回归无退化 |
| **M4 最终验收（P2 可选）** | 12/24–12/27 | 停机回归、预测分析；可选系统串行化 | 可选 CSR/`ECALL`/`MRET` 与计数器回归 | 可选 DiffTest；最终固定配置上板、性能报告与工程打包 | 已实现功能全量回归通过；现场演示稳定可复现；按时提交 |

<a id="system-progress"></a>

### 2.1 串口系统与 TinyOS

苏姜禹负责 TinyOS 功能设计与上板验证，代码由 AI 编写。小组成员协作完成 CPU 主体，共同设计测试用例、确定预期结果并核对仿真与实板结果。所有测试台及 `scripts/` 下的脚本均由 AI 编写。下表保留早期课程版的阶段记录。

| 阶段 | 设计依据 | [板上验证结果](BoardResults.md)（课程版帧 CRC32 `83F713EB`） | 验证材料 |
|---|---|---|---|
| S1 串口 | [端口、FIFO、MMIO](UartBoot.md) | 仿真、实板通过 | 连续收发、溢出和错误清除波形 |
| S2 启动 | [镜像布局和握手](UartBoot.md) | 仿真、实板通过 | 坏包拒绝、重传日志、写锁和首条指令 |
| S3 系统调用 | [帧与调用约定](Kernel.md) | 内核自检通过 | GETPID 返回值与 PC、错误调用 |
| S4 双任务 | [保存与恢复](Kernel.md) | 寄存器与任务交接检查通过 | 两组寄存器、栈、返回地址的交替轨迹 |
| S5 任务管理 | [轮转、阻塞与回收](Kernel.md) | 实板四任务并发，验证主动取消和自然退出 | [两次 ps 及计数增量](BoardResults.md#four-tasks)、串口唤醒、槽位复用和栈余量 |
| S6 完整演示 | [终端与实验](SystemValidation.md) | 按键排序、两种 Rider、前台矩阵乘法、后台素数统计和四项基准均已实测 | [人工会话](evidence/four-tasks.txt)、[自动日志](evidence/apps-session.txt)、逐轮计数、布线与资源报告 |

## 3. 验证结果

| 范围 | 结果与依据 |
| --- | --- |
| 模块与整核 | [18 个测试台](../tb/README.md)通过，含流水乘法、整核与 SoC |
| 程序与指令 | [60 项通过、2 项跳过](Programs.md)，另有 [55 种指令的定向检查](../tests/trace/) |
| 硬件实现 | [串口版 50 MHz 时序和资源](Timing.md#uart-final)，外部 I/O 约束范围见同节 |
| 系统 | [v1.5 分区装载与回收](BoardResults.md#live-v15)，[UART 引脚仿真和串口记录](evidence/tinyos-v15-load.txt) |
| 分支预测 | [同一镜像下的静态、1 位和 2 位预测对比](Performance.md) |

## 4. 测试计划

| 模块/层级 | 必测场景 | 负责人 |
|---|---|---|
| **IF / 预测** | 首条 PC=`RESET_PC`；Stall 保持；Redirect 与 Stall 同拍；误预测恢复；BHT 饱和与 BTB tag 冲突 | A / C |
| **Decoder / Imm / GPR** | 全量支持指令与非法编码；B/J 负偏移；CSR `zimm`；`x0` 恒零；WB 同拍旁路 | A |
| **Hazard / Forwarding** | 最新 MEM 写者优先；MEM Load 不可误用旧 WB；假依赖屏蔽；Load→ALU/Store 地址/Store 数据；Store→Load 冲突；（可选）无前递 RAW | A / C |
| **ALU / Branch** | 有/无符号比较、算术右移、JAL/JALR、目标非对齐检测、错误路径 Store 屏蔽 | B / C |
| **M 扩展** | `MULH`/`MULHSU`/`MULHU`；正负数除余；除零与 `-2^31 / -1` 溢出；启动当拍阻塞；连续 M 指令；复位中断 | B / A / C |
| **LSU / BRAM** | 四种 byte lane、符号/零扩展、SB/SH/SW 写掩码、自然对齐错误、读写互斥断言 | B / C |
| **CSR / Stop** | CSR 旧值与读写掩码；非法 CSR；`ECALL` 不退休；`MRET` 返回；`EBREAK`/故障后年轻指令无副作用；计数器写优先 | B / C |
| **整核回归** | 算术、循环、函数调用、访存、定向汇编、适配后的 `rv32ui`/`rv32um` | C（A/B 配合修复） |
| **FPGA 上板** | 镜像装载、按键复位、实际主频、MMIO 外设交互、时序与资源报告 | C / 全员 |

程序回归脚本区分 `PASS`、`FAIL`、`TIMEOUT`、`SKIP`（需标注原因），并保留各里程碑的可复现命令、配置参数与日志。

## 5. 性能对比实验

对比实验须在**同一程序、同一编译选项、同一功能开关与冷启动条件**下进行，先确认执行结果一致再统计性能：

| 配置名称 | `ENABLE_FORWARDING` | `BPU_MODE` | 说明 |
|---|---:|---:|---|
| **Baseline** | 1 | 0 | 完整前递 + 静态不跳转（P1 主对照） |
| **Optimized** | 1 | 2 | 完整前递 + BTB & 2-bit BHT（P1 目标配置） |
| 1-bit 对照 | 1 | 1 | 已纳入同镜像对比 |
| 无前递对照 | 0 | 0 | 仅用于功能回归 |

推荐基准程序涵盖数据依赖链、循环/分支密集、Load/Store 密集与综合计算四类裸机程序。

| 指标 | 统计口径 |
|---|---|
| **Cycles / Retired** | TB 统一从复位释放首个有效运行边沿计至 `halt` 提交边沿；退休数不含 `ECALL`、气泡与停机标记 |
| **CPI / IPC** | `cycles / retired` 与 `retired / cycles`（分母为 0 记 N/A） |
| **预测准确率** | 预测下一 PC 命中的已结算控制流指令数 ÷ 同类有效结算指令数 |
| **冒险停顿周期** | 按最终生效的控制原因单次归类：RAW/Load-Use、单端口冲突、M 等待、系统串行化；重定向次数单独记录，不重复累加 |
| **FPGA 资源与时序** | 同器件/工具/约束下记录 LUT、FF、DSP、BRAM、WNS 与实际工作时钟；若由 WNS 推算 Fmax 需注明换算口径 |

分析性能时需结合 CPI 与实际时钟周期综合评估总执行时间，避免忽略关键路径变长带来的频率损失。

## 6. Git 协作规范

工程生成、版本建议及 Git 操作步骤统一见 [Workflow.md](Workflow.md)。Vivado 工程由 `fpga/scripts/create_project.tcl` 生成至本地 `build/vivado/`，不进入 Git；各成员在任务开始时创建短期分支。

- `main` 保持可编译且回归通过；日常开发在短期特性分支（如 `feat/decoder`）进行，经 PR 合入。
- PR 至少经一名其他成员审阅，按仓库 PR 模板附改动说明与测试结果；涉及接口变更需同步更新 [Interface.md](Interface.md) 并经相关成员确认。
- 提交 Bug 时附带最小复现汇编或 TB、预期/实际行为、配置参数及关键波形截图。

## 7. 工程复现

[独立工程与课程包](Workflow.md#submission)列出了工程生成步骤、目录结构和运行入口。
