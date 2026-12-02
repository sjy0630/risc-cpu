# RV32IM_Zicsr Five-Stage Pipelined CPU

一个面向数字逻辑课程项目的 32 位 RISC-V 五级流水线处理器，由三人协作开发，目标是在 FPGA 上运行裸机程序，并通过自动化测试及微架构性能实验验证设计。

> 当前状态：架构与接口审阅阶段（v2.1 草案）。以下为项目目标和拟建目录，不代表 RTL、测试或 FPGA 已完成。待 M0 接口与存储时序验收后冻结。

## Features / 项目目标

- RV32I 整数数据通路，IF / ID / EX / MEM / WB 五级流水线。
- 数据前递、Load-Use 停顿、控制流重定向与完整 Valid 管理。
- 可切换静态预测、BTB + 1-bit BHT 与 BTB + 2-bit BHT。
- RV32M 乘除法扩展及多周期握手。
- Zicsr 与教学用途 Minimal M-Mode（ECALL/MRET、基本 CSR 与性能计数）。
- 同步 BRAM、最小 SoC / MMIO、整核回归测试和 FPGA 实现。
- 比较前递与动态预测对 CPI、分支预测准确率及 FPGA 资源/时序的影响。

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
├── rtl/                    # 待创建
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

本草案交付包只包含 README 与 `docs/`；其余目录将在实现阶段创建。

## Development roadmap / 进度

| 阶段 | 目标 | 状态 |
|---|---|---|
| M0 | 接口确认、同步 RAM 验证、工具链 | 待确认 |
| M1 | P0 模块级测试 | 未开始/未验证 |
| M2 | RV32I 五级流水线整核 | 未验证 |
| M3 | M 扩展与动态预测 | 未验证 |
| M4 | CSR、参考模型比对、FPGA 和性能实验 | 未验证 |

分工：A 负责前端与流水线控制，B 负责后端执行与特权状态，C 负责系统集成、整核验证与 FPGA。详见开发计划。

## Build & verification / 构建和验证

计划采用 Verilog RTL、RISC-V 裸机工具链、RTL 模拟器和 FPGA 综合工具。M0 将确定实际版本、板卡、链接地址、镜像格式及脚本。当前尚无可执行构建命令；脚本建立后在此补充最小仿真、整核回归、性能测试和 FPGA 构建步骤。测试目标包括定向用例、适配后的 `riscv-tests` 以及参考模型比较，不预先承诺所有上游测试可直接通过。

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
