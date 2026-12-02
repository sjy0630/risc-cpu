# RV32IM_Zicsr Five-Stage Pipelined CPU

一个面向数字逻辑课程项目的 32 位 RISC-V 五级流水线处理器，由三人协作开发，目标是在 FPGA 上运行裸机程序，并通过自动化测试及微架构性能实验验证设计。

> 当前状态：架构与接口审阅、RTL 空壳初始化阶段（v2.2 草案）。以下为项目目标和拟建目录，不代表 RTL 功能、测试或 FPGA 已完成。待 M0 接口与存储时序验收后冻结。

## Features / 项目目标

- RV32I 整数数据通路，IF / ID / EX / MEM / WB 五级流水线。
- 数据前递、Load-Use 停顿、控制流重定向与完整 Valid 管理。
- P0 静态不跳转预测；P1 实现 BTB + 2-bit BHT，作为最终目标微架构。预测策略仅在编译/综合前选择，不设置板上运行时切换入口。
- P0：同步 BRAM、最小 SoC / MMIO、整核回归、FPGA 上板和现场可视化展示，确保基础版本独立交付。
- P1：RV32M 乘除法扩展、多周期握手、性能计数与静态/动态预测对比。
- P2（可选）：Zicsr 与教学用途 Minimal M-Mode（ECALL/MRET、基本 CSR）、进一步参考模型比对；1-bit BHT 和无前递对照仅在有余力时实验。
- 最终 FPGA 固定使用已验证的配置，完整前递始终是交付目标，不需要切换按钮。

本项目不宣称完整 RISC-V 特权规范或 ISA 合规认证；不实现 MMU、Cache、压缩指令和乱序执行。EBREAK 使用教学停机约定。

## Architecture / 架构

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

IF/ID、ID/EX、EX/MEM、MEM/WB 传递数据、控制和有效位。控制与数据冒险由 Hazard Unit 与 Forwarding Unit 协同处理；EX 结算分支和多周期运算，MEM 处理访存，WB 提交。详细方案见架构文档。

## Repository layout / 建议目录

```text
.
├── README.md
├── docs/
│   ├── Architecture.md     # 架构、功能边界、设计取舍
│   ├── Interface.md        # 公共编码、完整端口与时序契约
│   └── Development.md      # 分工、里程碑、测试与验收
├── rtl/                    # 已创建接口空壳
│   ├── include/riscv_defines.vh
│   ├── frontend/           # PC/BPU、Decoder、ImmGen、RegFile、Hazard、Forwarding
│   ├── backend/            # ALU、Branch、MulDiv、LSU、CSR
│   ├── core/               # pipe_regs.v、cpu_top.v
│   └── soc/                # soc_top.v、BRAM、MMIO
├── tb/                     # 模块 TB、tb_top.v
├── tests/                  # 定向汇编、测试环境与参考模型适配
├── scripts/                # 构建、镜像转换、仿真、回归、性能统计
└── fpga/                   # 约束、综合/实现脚本
```

当前仓库包含 README、`docs/` 与 `rtl/` 接口骨架；其余目录将在实现阶段创建。空壳不具备 CPU 功能，详见 [RTL 说明](rtl/README.md)。

## Development roadmap / 进度

| 阶段 | 目标 | 状态 |
|---|---|---|
| M0 | 接口确认、同步 RAM 验证、工具链 | 待确认 |
| M1 | P0 模块级测试 | 未开始/未验证 |
| M2 | RV32I 五级流水线整核、基础 SoC 上板与演示 | 未验证 |
| M3 | M 扩展与 2-bit 动态预测、性能计数 | 未验证 |
| M4 | 可选 CSR / DiffTest、最终回归、性能分析、现场验收与提交 | 未验证 |

分工：A 负责前端与流水线控制，B 负责后端执行与特权状态，C 负责系统集成、整核验证与 FPGA。详见开发计划。

## Course deliverables / 课程交付

课程要求（《荣誉课实验要求-5.pdf》）：实现自主设计的 RISC CPU，使用 FPGA 验证并提供可视化接口，参加现场展示验收；2026 年 12 月 27 日晚 24:00 前在 elearning 提交压缩工程与实验报告，无需视频。提交格式、报告六项内容与 AI 使用声明见 [Development.md](docs/Development.md)。

板级展示建议采用拨码开关/按键输入、LED/七段数码管输出，通过 MMIO 运行计算或排序等裸机程序。板卡、地址及具体演示程序由团队在 M0 确认；不把建议当作教师强制指定方案。

## Build & verification / 构建和验证

计划采用 Verilog RTL、RISC-V 裸机工具链、RTL 模拟器和 FPGA 综合工具。M0 将确定实际版本、板卡、链接地址、镜像格式及脚本。当前仅提供 [RTL 空壳编译检查建议](rtl/README.md)，尚无功能仿真或 FPGA 构建脚本；脚本建立后在此补充最小仿真、整核回归、性能测试和 FPGA 构建步骤。测试目标包括定向用例、适配后的 `riscv-tests` 以及参考模型比较，不预先承诺所有上游测试可直接通过。

## Documentation / 工程文档

| 文档 | 内容 |
|---|---|
| [Architecture](docs/Architecture.md) | 功能范围、五级数据通路、微架构设计取舍 |
| [Interface](docs/Interface.md) | Verilog 端口、宏、段间寄存器、流水线与 BRAM 时序 |
| [Development](docs/Development.md) | 三人分工、开发里程碑、测试及性能评估 |

## References

- [RISC-V ISA specifications](https://docs.riscv.org/)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)

项目名称、成员信息和开源许可待团队决定，未预设许可证。
