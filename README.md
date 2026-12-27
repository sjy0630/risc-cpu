# RV32IM_Zicsr Five-Stage Pipelined CPU

面向数字逻辑课程的 32 位 RISC-V 五级流水线处理器（三人协作），目标是在 FPGA 上运行裸机程序，并通过自动化测试与微架构性能实验验证设计。

> **TinyOS 串口位流**默认使用 RV32IM + Zicsr、完整前递和 2 位动态分支预测（`BPU_MODE=2`）。**固定裸机镜像**默认使用 RV32I、完整前递和静态不跳转。先读 [RTL 指南](rtl/README.md)，再按 [程序构建与回归](docs/Programs.md) 运行第一段 C 程序。板级时序见 [Timing.md](docs/Timing.md)。

> **RV32M 乘除法**　四种乘法均可每拍发射一条独立指令，开启前递时紧邻的 EX 数据依赖停 1 拍。除法与取余采用 Radix-4，跳过被除数幅值的前导零字节，含启动和交付共占用 EX 2 至 18 拍。TinyOS 的 `prime` 已改用 `REMU`。见[架构说明](docs/Architecture.md)与[整核测试](tb/core/tb_mul_pipeline.v)。下方板测、时序与资源数据对应改动前的 v1.2 位流。新版需重新综合、布局布线并上板验证。

## TinyOS Live · 在运行中的系统里加载 C 应用

**[TinyOS Live v1.5 用户手册](docs/UserManual.md)**　[系统连接与启动](docs/UserManual.md#guide-01) · [C 应用程序开发](docs/UserManual.md#guide-04) · [应用编程接口](docs/UserManual.md#guide-05) · [故障排除](docs/UserManual.md#guide-07)

**TinyOS Live v1.5** 运行在 Basys3 的 RV32IM CPU 上。在增强终端输入 `ls` 可查看内置程序、电脑端[程序目录](software/programs)和已装入板子的程序。`ls -l` 还显示来源、状态和 PID。输入电脑端程序名后，终端自动按空闲分区编译或读取缓存，经串口上传。板上系统为程序分配 PID、初始数据、栈和寄存器现场，执行程序并返回输出。新增 `.c` 文件无需改 Shell 或重建固件。详见[更新日志](docs/CHANGELOG.md)。

从早期 Live 位流升级时先重建 Boot，再运行 `build_uart.tcl` 并通过 JTAG 配置板卡。仅下载新 ELF 无法启用乘除法单元。下方引用的历史实板固件为 v1.2，启动横幅为 `RV32IM+Zicsr`，系统帧 CRC32 为 `6A8C88EF`。在 v1.5 增强终端可输入 `arithmetic 12345 37` 验证硬件乘除，乘积、商和余数之和为 457122。

**四个任务槽，单核协作式调度。** Shell 常驻 PID 0。其余三个槽可运行三个不同的 AP03 程序，也可与内置外设任务混用。代码容量分别为 2、1、1 KiB，每个分区的静态数据容量为代码容量的一半。手动 `load PATH` 可保留三个分区镜像。用 `unload NAME` 释放已停止的镜像，或用 `load --full PATH` 替换全部空闲镜像，独占 4 KiB 代码和 2 KiB 数据区。已有 RV32IM + Zicsr Live 位流时只需更新系统固件与主机脚本。见[内核设计](docs/Kernel.md)、[应用格式](docs/LiveC.md#protocol)和[v1.5 分区加载实测](docs/evidence/tinyos-v15-load.txt)。

| 需要做什么 | 从这里开始 |
| --- | --- |
| 首次拉取、建工程、上板 | [部署步骤与配套镜像](docs/LiveC.md#deploy) |
| 生成可单独解压的 Vivado 工程 | [复制哪些文件、如何更新和验收](docs/Workflow.md#submission) |
| 使用增强版 Shell | [配套位流、键盘操作与上板验收](docs/Shell.md) |
| 现场改 C 程序 | [两分钟演示与 C API](docs/LiveC.md)、[示例目录](software/programs) |
| 同步报告 | [实板结论与图表来源](docs/BoardResults.md#live-v12)、[时序及资源对照](docs/Timing.md#timing-v12) |
| 核对测试依据 | [板上验收](docs/evidence/shell-v12-board.txt)、[在线加载](docs/evidence/shell-v12-live.txt)、[矩阵对照](docs/evidence/shell-v12-matrix.txt)、[Vivado 摘录](docs/evidence/shell-v12-implementation.txt) |

在 `tinyos >` 下输入 `sum`，按提示输入 `100`，应显示 `5050`。`fib`、`prime`、`sort`、`arithmetic` 和 `matmul` 也支持交互输入。可直接输入 `sort 12 -3 7` 排序，得到 `-3 7 12`。用 `dice` 后台启动骰子，按板上方向键掷骰，用 `kill dice` 停止。自己的程序放进 `software/programs/NAME.c`，保存后即可输入 `NAME`。仍可用 `load 路径` 手动装入程序，再用 `run app` 启动。

## 课程版基线与内置任务

以下素数统计及旧版资源数据对应课程版。请按上表单独引用TinyOS Live 的验收结果。

在 Basys3 上通过 UART 下载内核与应用镜像。TinyOS 支持前台计算、后台素数统计、跑马灯、LED 闪烁、拨码排序和四项性能基准。内核采用 M 态协作式轮转，提供 4 个任务槽。见[新版应用演示与板端数据](docs/BoardResults.md#os-apps)。

**2026-12-23 已在 Basys3 上验证。** Shell、blink、sort 和 prime 同时占用四个任务槽。后台统计一百万以内的素数期间，前台完成了矩阵乘法。统计结果为 78498，任务结束后 `ps` 恢复为三行。见[四任务复现与计数分析](docs/BoardResults.md#four-tasks)、[人工实测摘录](docs/evidence/four-tasks.txt)、[自动验收日志](docs/evidence/apps-session.txt)和[性能数据](docs/BoardResults.md#3-性能数据)。

课程版操作保留在[板卡准备和操作步骤](docs/BoardResults.md)。[系统总览](docs/System.md)、[串口引导](docs/UartBoot.md)、[内核设计](docs/Kernel.md)与[验收表](docs/SystemValidation.md)列出各模块的实现和验证依据。

```sh
# 仓库根目录，Ubuntu 24.04 的 RISC-V 裸机工具链
python3 scripts/build_system.py
python3 scripts/build_rider.py
# 在已配置 Vivado 的终端执行。首次构建要求 build/vivado 为空
vivado -mode batch -source fpga/scripts/build_uart.tcl
vivado -mode batch -source fpga/scripts/program_uart.tcl
# 下载主机需安装 pySerial。端口按实机替换
python scripts/download.py --port COM12 build/system/tinyos.elf
```

Windows 可在仓库根目录用 [uart.cmd](uart.cmd)。先运行 `.\uart.cmd COM12 check` 检查 Python 和 pySerial。板上已有 Shell 时用 `.\uart.cmd COM12` 接入，回车后试 `help`、`run blink`、`run swsort`、`ps`、`info`。

在只运行 Shell 时依次输入 `run blink`、`prime 1000000 &`、`time matmul 1234 5678`。LED 闪烁、后台素数统计与前台矩阵乘法加上 Shell 正好占满四槽。`matmul` 结束后用 `ps` 查看仍在运行的任务。若已有 `blink` 和 `swsort`，后台 `prime` 已占用最后一个槽，需先 `kill swsort` 或等待一个程序结束，再启动前台程序。

若要切换到**独立裸机镜像**，在 TinyOS 输入 `reboot`，看到 `READY` 后按 `Ctrl+]` 退出终端，再运行 `.\uart.cmd COM12 rider`。在裸机 Rider 中按 `?` 回读灯型，按 `q` 返回 Boot。再次等到 `READY` 并退出终端，用 `.\uart.cmd COM12 download` 重新启动 TinyOS。退出终端本身不会复位板卡。断电后需重新配置 FPGA。

## 项目目标与范围

- **P0（基础交付）**：RV32I 整数数据通路、IF/ID/EX/MEM/WB 五级流水线、完整数据前递、Load-Use 与单端口结构冒险处理、静态不跳转预测、同步 BRAM、最小 SoC/MMIO 以及 FPGA 现场展示。
- **P1（进阶微架构）**：RV32M 扩展（流水乘法、迭代除法）、BTB + 2-bit BHT 动态分支预测、性能计数及静/动态预测对比。
- **P2（可配置扩展）** 包含 Zicsr 与教学级 Minimal M-Mode（`ECALL`/`MRET` 与基础 CSR）、[Spike 差分比对脚本](scripts/difftest.py)及 1-bit BHT / 无前递对照实验。串口系统要求启用 CSR。DiffTest 的通过范围需单独记录。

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
| [tb](tb)、[tests](tests) | 模块与整核测试台、程序回归、系统测试和初始化镜像 |
| [software](software)、[scripts](scripts)、[uart.cmd](uart.cmd) | Boot、TinyOS、应用、构建脚本和串口工具 |
| [docs](docs)、[lab-report](lab-report) | 设计说明、实验记录和课程报告源稿 |
| `build/` | 本地生成的镜像、仿真结果、Vivado 工程和提交副本，Git 忽略 |

## 快速验证

从仓库根目录运行。Ubuntu 24.04 需要 Python 3、Git、`gcc-riscv64-unknown-elf` 和 `iverilog`。Windows 可用 WSL 执行相同命令。原有 Vivado 仿真入口保留。

```sh
python3 scripts/build_program.py data
python3 scripts/run_isa.py --program-expected 42
python3 scripts/run_isa.py
```

第一条生成 ELF 和两份镜像，第二条验证 C 程序退出值，第三条执行完整程序回归。首次全量回归需要获取固定版本的上游源码。没有交叉编译器时，可单独运行 `python3 scripts/run_isa.py --suite random --sim verilator`。Windows 没有 Icarus/Verilator 时，也可用 Vivado 2019.1 的 XSim 运行：`python scripts/run_isa.py --sim xsim --suite all --bpu 2`（需 `xvlog`/`xelab`/`xsim` 在 PATH）。

| 测试层 | 覆盖 | 结果 |
|---|---|---|
| [模块、整核与默认 SoC](tb/README.md) | 18 个测试台，含乘法流水线、四种整核配置和 UART | Verilator 5.054 通过 18 项 |
| [上游指令用例](docs/Programs.md) | RV32I 和 RV32M，适配本项目的停机协议 | 41 + 8 项通过，2 项跳过 |
| [TinyOS Live v1.4](docs/evidence/tinyos-v14-sim.txt) | 主机、内核、完整 UART 引脚仿真 | AP03 三程序并发、分区校验、前后台、参数及输出 |
| [TinyOS Live v1.3](docs/evidence/tinyos-v13-sim.txt) | 主机、内核、完整 UART 引脚仿真 | 75 项主机测试、4 组内核测试、AP01 / AP02 与设备互斥回归 |
| [TinyOS Live v1.2](docs/BoardResults.md#live-v12) | 主机工具、矩阵乘法、串口、四任务与在线加载 | 55 项主机测试、60 组随机矩阵和两套实板验收通过 |
| [本地程序](docs/Programs.md) | 汇编签名、C 数据初始化、流水线冒险、8 组随机写回比对 | 11 项通过 |

[首次自动回归](https://github.com/sjy0630/risc-cpu/actions/runs/49749236539) 共 60 项通过，2 项跳过。跳过项为 `fence_i` 和 `ma_data`。该版另有 17 个常规测试台。当前新增的乘法流水线测试单独计入模块与整核回归。测试范围、失败排查和自定义程序见 [Programs.md](docs/Programs.md)。2026-12-23 在 Windows 用 Vivado XSim、BPU=2 复测完整回归同样为 60 通过、2 跳过（见 [Performance.md](docs/Performance.md) 第 6 节）。

在 Vivado 命令行可执行 `python scripts/run_sim.py`，或用 `python scripts/run_sim.py tb_top tb_soc` 只跑整核与默认演示。

性能对比（BPU 0 与 2）见 [Performance.md](docs/Performance.md)；Vivado 环境下可执行
`python scripts/run_perf.py --sim xsim`，或安装 Icarus Verilog 后执行 `python scripts/run_perf.py`。

## Basys3 演示

在仓库根目录的 Vivado Tcl Console 执行以下命令，使用 100 MHz 直连顶层和仓库自带的拨码开关演示。

```tcl
set use_basys3_50mhz 0
set use_custom_program 0
source fpga/scripts/create_project.tcl
```

把第一个变量设为 1 可选择 MMCM 分频的 50 MHz 顶层。把第二个变量设为 1 可选择 `build/program/` 中生成的双镜像。切换方法和工程重建要求见 [Workflow.md](docs/Workflow.md)。

[布线记录](docs/Timing.md)中，`eb2abef` 的默认演示在 100 MHz 下 WNS 为 +0.406 ns。自定义排序镜像在 100 MHz 下 WNS 为 −3.867 ns，改用 50 MHz 后为 +4.038 ns。课程版串口系统在 50 MHz 下 WNS 为 +1.443 ns，WHS 为 +0.032 ns。[历史 v1.2 串口位流](docs/Timing.md#timing-v12)在 50 MHz 下 WNS 为 +0.897 ns，WHS 为 +0.011 ns。

## 课程交付

在仓库根目录生成独立的 50 MHz UART 工程。已备好两份 Boot 镜像时可直接执行第二条命令。

```sh
python3 scripts/build_system.py
vivado -mode batch -source fpga/scripts/create_submission.tcl
```

把 `build/submit/` 下的 **`risc_cpu.xpr` 和整个 `risc_cpu.srcs/`** 放进提交包的 `工程/`，即可在其他目录仿真、综合。TinyOS 串口演示还要带上 ELF 和主机工具，详见[提交步骤](docs/Workflow.md#submission)。

常规建工程脚本同样默认复制源码，输出到 `build/vivado/`。修改仓库 RTL、测试台、约束或固化镜像后须重建副本。需要实时引用时按[协作指南](docs/Workflow.md)设置 `use_project_copy 0`。

团队分工：A 负责前端与流水线控制，B 负责后端执行与特权状态，C 负责系统集成、整核验证与 FPGA 上板，详见 [Development.md](docs/Development.md)。

依据《荣誉课实验要求-5.pdf》，本项目需完成自主设计的 RISC CPU、FPGA 上板验证与可视化展示，并参加现场验收；压缩工程与实验报告于 **2026 年 12 月 27 日 24:00** 前提交至 elearning（无需视频）。报告大纲、目录格式与 AI 使用声明要求见 [Development.md](docs/Development.md)。

## 工程文档

| 文档 | 内容 |
|---|---|
| [BoardResults.md](docs/BoardResults.md) | 上板复现、实测回归、性能与限制 |
| [System.md](docs/System.md) | 系统结构、交付范围、Shell 与应用行为 |
| [UartBoot.md](docs/UartBoot.md) | UART 外设、Boot ROM、RV01 协议与故障恢复 |
| [Kernel.md](docs/Kernel.md) | 栈布局、陷入与返回、系统调用、任务管理 |
| [SystemValidation.md](docs/SystemValidation.md) | 分阶段验收、上板演示、性能口径与报告图表 |
| [Programs.md](docs/Programs.md) | 裸机工具链、镜像、程序回归与波形 |
| [Performance.md](docs/Performance.md) | BPU 性能基准、统计口径与实测结果 |
| [性能验证报告（PDF）](docs/RV32IM_性能验证报告_2026-12-23.pdf) | BPU/FPGA/完整回归汇总；DOCX 同目录 |
| [Timing.md](docs/Timing.md) | 100 MHz 访存通路优化和布线记录 |
| [Architecture.md](docs/Architecture.md) | 功能范围、五级数据通路、微架构设计取舍 |
| [Interface.md](docs/Interface.md) | 公共宏、模块端口、段间寄存器、流水线与 BRAM 时序 |
| [Development.md](docs/Development.md) | 三人分工、开发里程碑、测试方案与性能评估口径 |
| [Workflow.md](docs/Workflow.md) | 本地 Vivado 工程生成、Git 协作、交付归档 |
| [CHANGELOG.md](docs/CHANGELOG.md) | TinyOS 终端与 Shell 更新日志 |

## 参考资料

- [RISC-V ISA Specifications](https://docs.riscv.org/)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
