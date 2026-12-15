# RV32IM_Zicsr Five-Stage Pipelined CPU

面向数字逻辑课程的 32 位 RISC-V 五级流水线处理器（三人协作），目标是在 FPGA 上运行裸机程序，并通过自动化测试与微架构性能实验验证设计。

> 已完成流水级集成和定向仿真。建议从 [RTL 阅读指南](rtl/README.md) 和 [cpu_top.v](rtl/core/cpu_top.v) 开始，跟一条 Load 和一条 Store 看波形。Basys3 演示请选下文的 50 MHz 配置。

## 项目目标与范围

- **P0（基础交付）**：RV32I 整数数据通路、IF/ID/EX/MEM/WB 五级流水线、完整数据前递、Load-Use 与单端口结构冒险处理、静态不跳转预测、同步 BRAM、最小 SoC/MMIO 以及 FPGA 现场展示。
- **P1（进阶微架构）**：RV32M 乘除法扩展（多周期握手）、BTB + 2-bit BHT 动态分支预测、性能计数及静/动态预测对比。
- **P2（可选扩展）**：Zicsr 与教学级 Minimal M-Mode（`ECALL`/`MRET` 与基础 CSR）、参考模型比对（DiffTest），以及 1-bit BHT / 无前递对照实验。

**功能边界**：本项目聚焦教学与板级验证，不实现 MMU、Cache、压缩指令（C 扩展）、原子指令、外部中断及乱序执行；`EBREAK` 约定为测试停机指令；分支预测与前递开关均为编译/综合期常量，FPGA 最终固定部署已验证配置。

## 代码从哪里读起

[CPU 顶层](rtl/core/cpu_top.v) 按 IF、ID、EX、MEM、WB 排列实例。每个流水级负责数据选择，三个全局控制单元分别处理前递、停顿与冲刷、停机。四组段间寄存器仍在 [pipe_regs.v](rtl/core/pipe_regs.v) 中定义。

| 目录 | 内容 |
|---|---|
| [rtl/if_stage](rtl/if_stage)、[rtl/id_stage](rtl/id_stage) | PC、预测、译码、立即数、寄存器堆 |
| [rtl/ex_stage](rtl/ex_stage)、[rtl/system](rtl/system) | ALU、分支、乘除、CSR 与异常 |
| [rtl/mem_stage](rtl/mem_stage)、[rtl/wb_stage](rtl/wb_stage) | 访存端口、字节对齐、写回和退休 |
| [rtl/control](rtl/control)、[rtl/core](rtl/core) | 流水线控制、段间寄存器与整核连接 |
| [rtl/soc](rtl/soc)、[fpga](fpga) | 同步 BRAM、MMIO、板级时钟、XDC 与建工程脚本 |
| [tb](tb)、[tests/mem](tests/mem)、[scripts](scripts) | 测试台、镜像与仿真入口 |

## 构建与验证

从配置好 Vivado 的终端进入仓库根目录。可按[测试目录](tb/README.md)或模块名选择，省略参数时会运行全部 13 个测试台。

```sh
python scripts/run_sim.py --list
python scripts/run_sim.py tb_if tb_top tb_soc
python scripts/run_sim.py ex_stage
```

[整核测试](tb/core/tb_top.v) 同时对照四种配置，覆盖前递与停顿、分支恢复、访存、M 扩展和基本 CSR/异常处理。[SoC 测试](tb/soc/tb_soc.v) 运行默认镜像，开关原值送 LED，高低字节之和送数码管。完整测试范围和程序见 [RTL 阅读指南](rtl/README.md)。

### Basys3 工程

旧工程仍引用 `rtl/frontend`、`rtl/backend` 或原先平铺的测试文件时，先按 [Workflow.md](docs/Workflow.md) 保留旧工程并重新建工程。在仓库根目录的 Vivado Tcl Console 执行以下命令。

```tcl
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

板载输入仍为 100 MHz，`basys3_top` 内的 MMCM 生成 50 MHz 系统时钟。若不设置变量，脚本保留原来的 `soc_top` 直连 100 MHz 方式，**本次实现未满足该频率的时序约束**。

### 实现记录

Vivado 2019.1，器件 `xc7a35tcpg236-1`，使用现有 Basys3 XDC、默认演示程序、前递开启、静态不跳转、M 和 CSR 关闭。下表取自 `synth_design → opt_design → place_design → route_design` 后的 `report_timing_summary` 和 `report_drc`。两组均使用 8 个 BRAM tile。

| 顶层 | 系统时钟 | WNS | WHS | DRC 违规 |
|---|---:|---:|---:|---:|
| `basys3_top` | 50 MHz | +2.032 ns | +0.135 ns | 0 |
| `soc_top` | 100 MHz | −4.535 ns | +0.088 ns | 0 |

100 MHz 直连时有 792 / 4,964 个建立时间端点违例。最慢路径经过前递、分支判断和取指地址选择，详见[时序分析](docs/Architecture.md#timing)。这些数据只适用于上述实现和已约束路径。50 MHz 配置使用 1,913 个 LUT、1,770 个寄存器。变更程序、预测器或扩展后请重新实现。实物板演示、完整 `riscv-tests`、性能对比和最终验收仍待完成。

## 课程交付

团队分工：A 负责前端与流水线控制，B 负责后端执行与特权状态，C 负责系统集成、整核验证与 FPGA 上板，详见 [Development.md](docs/Development.md)。

依据《荣誉课实验要求-5.pdf》，本项目需完成自主设计的 RISC CPU、FPGA 上板验证与可视化展示，并参加现场验收；压缩工程与实验报告于 **2026 年 12 月 27 日 24:00** 前提交至 elearning（无需视频）。报告大纲、目录格式与 AI 使用声明要求见 [Development.md](docs/Development.md)。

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
