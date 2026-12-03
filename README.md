# RV32IM_Zicsr Five-Stage Pipelined CPU

面向数字逻辑课程的 32 位 RISC-V 五级流水线处理器（三人协作），目标是在 FPGA 上运行裸机程序，并通过自动化测试与微架构性能实验验证设计。

> 当前进度：M0 阶段（架构与接口审阅、RTL 空壳已建立，待同步存储时序验证后冻结接口）。

## 项目目标与范围

- **P0（基础交付）**：RV32I 整数数据通路、IF/ID/EX/MEM/WB 五级流水线、完整数据前递、Load-Use 与单端口结构冒险处理、静态不跳转预测、同步 BRAM、最小 SoC/MMIO 以及 FPGA 现场展示。
- **P1（进阶微架构）**：RV32M 乘除法扩展（多周期握手）、BTB + 2-bit BHT 动态分支预测、性能计数及静/动态预测对比。
- **P2（可选扩展）**：Zicsr 与教学级 Minimal M-Mode（`ECALL`/`MRET` 与基础 CSR）、参考模型比对（DiffTest），以及 1-bit BHT / 无前递对照实验。

**功能边界**：本项目聚焦教学与板级验证，不实现 MMU、Cache、压缩指令（C 扩展）、原子指令、外部中断及乱序执行；`EBREAK` 约定为测试停机指令；分支预测与前递开关均为编译/综合期常量，FPGA 最终固定部署已验证配置。

## 架构概览

```text
 IMEM -> IF -> ID -> EX -> MEM -> WB
          ^          |      ^     |
          | redirect |      |     | writeback
          +----------+      +-----+ store-data forwarding
                     ^            |
                     +------------+ forwarding
                     |      |
                 Load req  Store / Load response
                     +-- DMEM / MMIO --+
```

四组段间寄存器（IF/ID、ID/EX、EX/MEM、MEM/WB）统一传递数据、控制信号与有效位。数据与控制冒险由 `hazard_unit` 与 `forwarding_unit` 协同处理；EX 负责算术、分支结算、多周期乘除及 CSR，MEM 负责访存对齐与写入，WB 负责结果写回与指令退休。完整设计见 [Architecture.md](docs/Architecture.md)。

## 目录结构

```text
.
├── README.md
├── .gitignore
├── docs/
│   ├── Architecture.md     # 架构、功能边界与设计取舍
│   ├── Interface.md        # 公共编码、模块端口与时序契约
│   ├── Development.md      # 三人分工、里程碑、测试与验收计划
│   └── Workflow.md         # Git 与 Vivado 工程协作
├── rtl/                    # RTL 源码（当前为接口空壳）
│   ├── include/riscv_defines.vh
│   ├── frontend/           # PC/BPU、Decoder、ImmGen、RegFile、Hazard、Forwarding
│   ├── backend/            # ALU、Branch、MulDiv、LSU、CSR
│   ├── core/               # pipe_regs.v、cpu_top.v
│   └── soc/                # soc_top.v、BRAM、MMIO
├── tb/                     # 模块级与整核 Testbench（待建）
├── tests/                  # 定向汇编、测试环境与参考模型适配（待建）
├── scripts/                # 构建、镜像转换、仿真、回归与性能统计脚本（待建）
├── fpga/
│   ├── constraints/basys3.xdc
│   └── scripts/create_project.tcl
└── build/vivado/           # 本地生成，不进入 Git
```

RTL 空壳说明与语法检查命令见 [rtl/README.md](rtl/README.md)。

## 开发进度

| 阶段 | 核心目标 | 状态 |
|---|---|---|
| M0 | 接口冻结、同步 RAM 时序验证、工具链就绪 | 进行中 |
| M1 | P0 基础模块实现与单元测试 | 待开始 |
| M2 | RV32I 五级流水线整核、基础 SoC 上板与演示 | 待开始 |
| M3 | M 扩展与 2-bit 动态预测、性能对比实验 | 待开始 |
| M4 | 可选 CSR / DiffTest、最终回归、性能分析、现场验收与提交 | 待开始 |

团队分工：A 负责前端与流水线控制，B 负责后端执行与特权状态，C 负责系统集成、整核验证与 FPGA 上板，详见 [Development.md](docs/Development.md)。

## 课程交付与板级展示

依据《荣誉课实验要求-5.pdf》，本项目需完成自主设计的 RISC CPU、FPGA 上板验证与可视化展示，并参加现场验收；压缩工程与实验报告于 **2026 年 12 月 27 日 24:00** 前提交至 elearning（无需视频）。报告大纲、目录格式与 AI 使用声明要求见 [Development.md](docs/Development.md)。

板级展示计划采用拨码开关/按键输入与 LED/七段数码管输出，CPU 通过 MMIO 运行计算或排序等裸机程序；目标板卡为 Basys3；地址映射及演示程序将在 M0 阶段确认。

## 构建与验证

推荐团队使用 Vivado 2019.1（待全员确认）。关闭已有 Vivado 工程，在 Tcl Console 中进入本地仓库根目录并执行：

```tcl
cd {D:/Projects/risc-cpu}
source fpga/scripts/create_project.tcl
```

生成 `build/vivado/risc_cpu.xpr`，RTL/XDC 直接引用 Git 工作区，不复制源码。已有工程不会被覆盖；新增或删除源文件后按 [Workflow.md](docs/Workflow.md) 更新或重建工程。当前仍为 RTL 骨架，不代表整核已通过综合或运行测试。


项目计划采用 Verilog-2001 RTL、RISC-V 裸机 GCC 工具链、RTL 仿真器及 FPGA 综合工具（软件工具链、仿真器版本将在 M0 确定后补充）。验证包含定向汇编用例、适配后的 `riscv-tests` 以及可选的参考模型比对。当前阶段的空壳语法检查见 [rtl/README.md](rtl/README.md)。

## 工程文档

| 文档 | 内容 |
|---|---|
| [Architecture.md](docs/Architecture.md) | 功能范围、五级数据通路、微架构设计取舍 |
| [Interface.md](docs/Interface.md) | 公共宏、模块端口、段间寄存器、流水线与 BRAM 时序 |
| [Development.md](docs/Development.md) | 三人分工、开发里程碑、测试方案与性能评估口径 |
| [Workflow.md](docs/Workflow.md) | 本地 Vivado 工程生成、Git 协作、交付归档 |

## 参考资料

- [RISC-V ISA Specifications](https://docs.riscv.org/)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
