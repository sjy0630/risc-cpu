# Architecture — CPU 架构设计

> v2.2 课程交付审阅稿 | 三人合作的数电课程项目。本文描述架构目标和设计取舍；信号、位宽、周期契约以 [Interface.md](Interface.md) 为准。所有功能均为计划目标，尚未宣称实现或通过测试。

## 1. 项目目标与边界

从零设计一个可综合、顺序发射/顺序完成的 32 位 RISC-V 五级流水线处理器，并构建可自动化仿真与 FPGA 上板验证的最小 SoC。目标指令集为 RV32IM_Zicsr，特权功能限于教学用途的 Minimal M-Mode 子集，不宣称完整 ISA/特权一致性。

| 层级 | 功能范围 | 目标 |
|---|---|---|
| P0 | RV32I 基础整数数据通路、五级流水线、完整前递、Load-Use、静态不跳转、同步存储、MMIO、整核验证及 FPGA 展示 | 可独立完成课程交付 |
| P1 | RV32M 全部 8 条乘除指令、BTB + 2-bit BHT、性能计数、静态/动态预测对比 | 进阶微架构与更复杂的演示程序 |
| P2（可选） | Zicsr 六条 CSR 指令、最小机器模式 ECALL/MRET、深入参考模型比较（DiffTest）；可选 1-bit BHT 与无前递对照 | 不阻塞 P0/P1 交付 |

P0 的 RV32I 目标覆盖整数 ALU、移位、比较、LUI/AUIPC、六种条件分支、JAL/JALR、字节/半字/字访存。FENCE 在固定延迟、顺序内存模型下作为无额外副作用的顺序指令；EBREAK 采用教学停机约定；ECALL 在 P2 实现；FENCE.I（Zifencei）、压缩指令、原子指令、中断、多特权级、MMU、Cache 和乱序执行不属于本版。非法编码与非对齐访问采用故障停机而非完整异常体系；不支持自修改代码。不得据此声称通过所有 RISC-V 合规测试。

## 2. 顶层架构

```mermaid
flowchart LR
    IMEM[同步 IMEM] --> IF[IF: PC/BPU]
    IF --> R1[[IF/ID]] --> ID[ID: Decode/Imm/RegFile]
    ID --> R2[[ID/EX]] --> EX[EX: ALU/M/Branch/CSR]
    EX --> R3[[EX/MEM]] --> MEM[MEM: LSU/Store]
    MEM --> R4[[MEM/WB]] --> WB[WB: 写回/退休]
    IF --> IMEM
    EX -->|重定向/预测更新| IF
    WB -->|写回| ID
    MEM -->|非 Load 前递| EX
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

统一单时钟上升沿，低有效同步复位。PC 与全部通用寄存器均为 32 位；32 个 GPR，x0 恒零。四组段间寄存器将数据与控制信号一起传递，独立 valid 标识真实指令或气泡。

| 阶段 | 主要职责 | 相关模块 |
|---|---|---|
| IF | 同步取指、PC 更新、预测下一 PC | `pc_bpu.v`、IMEM |
| ID | 指令译码、立即数拼接、GPR 读取与相关性判断 | `decoder.v`、`imm_gen.v`、`regfile.v`、`hazard_unit.v` |
| EX | 前递选择、ALU/分支/乘除/CSR；Load 请求提前发出 | `forwarding_unit.v`、`alu.v`、`branch_resolve.v`、`mul_div.v`、`csr_file.v` |
| MEM | Load 对齐扩展、Store 写入与 Store 数据前递 | `lsu_align.v`、DMEM/MMIO |
| WB | 写回数据选择、GPR 提交、指令退休、停机标记 | `cpu_top.v`、`regfile.v` |

`pipe_regs.v` 与 `cpu_top.v` 由 C 负责连接所有阶段；A/B 的技术职责见 [Development.md](Development.md)。

## 3. 关键微架构选择

### 3.1 流水线与数据冒险

EX/MEM→EX 与 MEM/WB→EX 前递；寄存器堆 WB 同拍旁路；MEM/WB→MEM 提供 Store 数据前递。非 Load 写回结果统一汇聚，包含 ALU/M、PC+4、CSR 旧值。Load 使用 WB 数据，普通 Load-Use 停一拍。动态控制区分源寄存器是否真正被指令使用。完整前递为所有交付配置的固定功能；无前递仅是可选对照实验，若实施则必须补全 RAW 停顿并验证正确性，不要求预先实现。

### 3.2 控制冒险

P0 使用 predict-not-taken；P1 采用直接映射 BTB + 2-bit BHT，具体表容量在 M0 确认。静态/动态策略用于不同编译或综合配置的对比，1-bit BHT 仅为可选补充实验；最终 FPGA 固定一种已验证策略（目标为 2-bit BHT），不需要按键、拨码开关或运行时预测选择电路，也不要求同时保留多套预测器。EX 根据真实下一 PC 和 IF 携带的预测下一 PC 比较；预测错误冲刷年轻指令。JALR 强制清零目标 bit0；无 C 扩展，因此实际控制流目标仍须四字节对齐。

### 3.3 多周期执行

M 扩展采用 start/busy/done 握手，操作数在启动边沿锁存；EX 未完成时冻结前端，较老 MEM/WB 指令继续流动。结果完成后允许 EX 指令进入 MEM。乘法与除法内部延迟由 B 决定；正确性包括高位乘积、有符号溢出、除零等边界情况。

### 3.4 存储器与 SoC

Harvard 结构，独立 IMEM 与单逻辑端口 DMEM。建议统一使用同步一拍 BRAM 语义，Load 在 EX 发读请求，MEM 扩展返回数据；Store 在 MEM 写入。Store 紧随 Load 可使用数据前递；Load 紧随 Store 需要结构冒险停顿，避免单端口冲突。IMEM 的地址前移必须保持 PC/指令/预测元数据一致。该方案须通过 M0 波形验证。

CPU 对外为固定延迟字节地址接口；SoC 负责 BRAM、镜像装载、地址译码与 MMIO。M0 确认板卡、容量、地址映射、链接脚本、测试出口和工具链。没有通用可变延迟总线的承诺。

### 3.5 课程上板与可视化展示（P0）

教师要求必须使用 FPGA 实现并提供可视化展示接口，现场验收；板卡和外设类型未指定。建议采用最小 SoC：拨码开关和消抖按键输入、LED 和七段数码管输出，CPU 通过普通 Load/Store 访问 MMIO，外设不代替 CPU 执行计算。具体板卡、端口、地址映射及显示规则在 M0 冻结，建议初稿见 Interface。

基础演示可采用 RV32I 加减计算或数组排序；进阶版本可加入乘除法、复杂循环/矩阵运算和性能统计。基础演示不得依赖尚未实现的 M 或 CSR。板上按键仅用于复位、程序输入或交互控制，不用于切换预测器或前递。

### 3.6 CSR、异常与指令退休（P2；故障停机与 EBREAK 属于 P0）

Minimal M-Mode 支持经确认的少量 CSR（包括 mstatus、mtvec、mepc、mcause、mhartid、mcycle/minstret）。系统指令等待较老指令排空，并限制年轻指令进入 EX；ECALL 更新异常状态并跳转，独立报告 trap，不退休；MRET 恢复机器模式状态并返回。EBREAK 为测试停机标记，故障也使用有原因编码的停机路径；均在 EX 阻止年轻指令，WB 完成停止。具体 CSR 地址、访问掩码和计数规则见接口文档。

## 4. 正确性与性能目标

正确性优先于 CPI。所有配置应运行相同的适用指令测试和程序，检查 PC、GPR、存储写入与异常/停机。使用参考模型时显式适配教学停机和最小机器模式差异。

主要对比完整前递下的静态不跳转与 BTB + 2-bit BHT：CPI、总周期、预测准确率、重定向次数、冒险停顿周期、FPGA LUT/FF/DSP/BRAM 与综合时序。硬件周期/退休计数可独立于 P2 CSR 暴露或由 TB 统计；1-bit BHT 和无前递实验均可选。报告实际时钟、程序、配置和采样边界，不预设任何性能提升或资源数据。实验矩阵与验收见 [Development.md](Development.md)。

## 5. 参考资料

- [RISC-V Unprivileged ISA](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
- [RISC-V Zicsr 规范](https://docs.riscv.org/reference/isa/unpriv/zicsr.html)
- [RISC-V Privileged ISA](https://docs.riscv.org/reference/isa/priv/priv-index.html)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
- [AMD 7 Series BRAM SDP Macro（UG953）](https://docs.amd.com/r/2021.1-English/ug953-vivado-7series-libraries/BRAM_SDP_MACRO)（若采用 7 系列 FPGA；具体器件和 RAM 模式以 M0 实测为准）
