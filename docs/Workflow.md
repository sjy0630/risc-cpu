# FPGA 工程与三人 Git 协作指南

> 复现运行时加载请使用 `main` 和[部署步骤](LiveC.md#deploy)。下方默认工程的固定镜像选项不能启动 TinyOS Live。

## 1. 统一开发环境

- 板卡：Digilent Basys3，器件 `xc7a35tcpg236-1`，板载输入时钟 100 MHz。
- Vivado 使用 2019.1。安装时选择 Artix-7 器件支持。不要求安装额外的 board files。
- 在仓库内维护 RTL、测试台和约束。脚本默认复制一份可移交的工程，修改工程副本不会回写仓库。需要实时引用源码时见第 3 节。
- Vivado 的工程文件与中间产物放在本地 `build/vivado/`，由 Git 忽略；不提交 .xpr、缓存及日常 bitstream。
- 默认演示镜像、测试源程序和生成脚本进入版本控制。自定义程序的 ELF 和镜像由脚本生成到 `build/program/`，不提交中间产物。

## 2. 创建工程

在终端进入自己的仓库目录：

```bash
git clone https://github.com/sjy0630/risc-cpu.git
cd risc-cpu
```

已有仓库的成员请先保存本地改动。在 `main` 上执行 `git pull --ff-only origin main`。若之前仅克隆旧分支，见[切换到主线](LiveC.md#deploy)。

打开 Vivado，先关闭旧工程，在 Tcl Console 执行（替换为你的真实路径）：

```tcl
cd {D:/Projects/risc-cpu}
set use_project_copy 1
set use_uart_boot 0
set use_custom_program 0
set use_basys3_50mhz 0
source fpga/scripts/create_project.tcl
```

也可在已配置 Vivado 的命令行、仓库根目录执行：

```bash
vivado -mode batch -source fpga/scripts/create_project.tcl
```

默认生成 `build/vivado/risc_cpu.xpr` 和同级的 `risc_cpu.srcs/`。只建工程，不执行综合或实现，也不会覆盖已有工程。GUI 可直接继续使用，batch 模式结束后打开 XPR。设计顶层默认为 100 MHz 的 `soc_top`，仿真顶层为 `tb_top`。切换测试台时在 Simulation Sources 中右键选择 Set as Top。

需要 50 MHz 时，在建工程前设置以下变量。`basys3_top` 用 MMCM 将 Basys3 的 100 MHz 时钟分频。时序结果见 [Timing.md](Timing.md)。

```tcl
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

复用 Tcl 会话时，变量会保留。用 `set use_basys3_50mhz 0` 恢复直连时钟，测试分组和命令见[测试台索引](../tb/README.md)。

### 2.1 切换到 C 或汇编程序

1. 按 [Programs.md](Programs.md) 构建和仿真，例如在仓库根目录执行 `python3 scripts/build_program.py data`。应生成 `build/program/imem.hex` 和 `build/program/dmem.hex`。
2. 保留 `build/program`，按第 3 节选一个空的工程目录。在仓库根目录执行以下 Tcl 命令。

```tcl
set use_uart_boot 0
set use_custom_program 1
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

3. 脚本检查两份镜像并设置 `CUSTOM_PROGRAM`。更换固定程序后，先重新构建镜像，再重建独立工程，重新综合、实现、检查时序并生成和下载位流。恢复默认演示时将 `use_custom_program` 设为 0 并重建。

自定义程序沿用默认 RV32I 参数。`tb_soc` 固定验证拨码开关演示，验证自定义镜像请用 `run_isa.py --program-expected`。

<a id="system-project"></a>

### 2.2 串口引导工程

下面展示手工建工程选项，前置条件为准备好 [Boot 镜像](Programs.md#system-build)。也可使用[一键构建和易失性配置脚本](BoardResults.md)，两种方式任选一种。固定模式仍按第 2、2.1 节操作。

```tcl
set use_uart_boot 1
set use_basys3_50mhz 1
set use_custom_program 0
source fpga/scripts/create_project.tcl
```

1. `use_uart_boot` 默认 0。启用后检查上面三个开关的组合，并确认 `build/boot/boot_rom.hex`、`build/boot/boot_dmem.hex` 可读、深度正确。冲突或缺文件时停止，给出原因。切回旧配置需显式清零该变量并重建工程。
2. 在 `basys3_top` 确认 MMCM 输出 50 MHz，UART、CPU、BRAM 共用时钟。按[接口表](Interface.md#uart-boot-interface)核对实际展开的参数和复位 PC。两种模式均保留已约束的 UART 引脚。固定模式忽略 RX，TX 保持空闲高。
3. 先验证 Boot 初始指令和常量，再按[系统时序验收](Timing.md#system-timing)完成综合、实现、生成位流和上板。接线和串口参数见[引导规格](UartBoot.md)。另设系统仿真顶层，保留原 `tb_soc` 的默认用例。
4. 固定该位流，依次下载微程序和系统镜像，验证复位、换程序及错误恢复。现场使用前关闭其他串口工具。按[验收表](SystemValidation.md)记录每次下载的镜像版本与结果。

## 3. 日常同步与新增文件

| 用法 | 如何更新 |
|---|---|
| 独立工程（默认，`set use_project_copy 1`） | 编辑仓库源码、拉取更新或更换固化镜像后，在空目录重新建工程。只点 Reset Run 会继续使用旧副本。 |
| 引用式开发（`set use_project_copy 0`） | 仅在 `build/vivado/` 使用。修改同名文件后重新仿真或综合，新增、删除、移动文件后重建。工程依赖原仓库，不适合单独移交。 |

已有工程时，先保存波形、报告和 GUI 设置。关闭工程后可以移走旧目录，或在独立模式下指定另一个空目录，如 `set project_output_dir [file normalize build/submit]`。用 `unset -nocomplain project_output_dir` 恢复默认路径。旧版 XPR 的引用关系不会自动改变。

共享设置应写入 Tcl、XDC 或源码。仓库的 `python scripts/run_sim.py` 仍以 `BATCH_SIM` 直接读取仓库文件。

## 4. Git 协作（短期 feature branch）

A：前端与流水线控制；B：后端执行；C：系统集成与 FPGA。现有职责见 [Development.md](Development.md)。各成员按实际任务建立短期分支，不需要预建长期空分支。

开始任务：

```bash
git switch main
git pull --ff-only
git switch -c feat/alu
```

实现并通过本模块测试后（以 ALU 为例）：

```bash
git status
git add rtl/ex_stage/alu.v tb/ex_stage/tb_alu.v
git commit -m "feat: implement RV32I ALU"
git push -u origin feat/alu
```

在 GitHub 发起 PR，至少一名其他成员审阅；说明改动、测试结果及接口影响。main 在 M0 保持接口与语法一致，M1 起逐步要求已有回归通过。接口变更须经相关负责人确认并同步 Interface.md。禁止无沟通覆盖其他成员代码或强推 main。PR 合并后删除已完成的 feature 分支。

正在开发时同步 main（先提交或 stash 自己的修改）：

```bash
git fetch origin
git merge origin/main
```

有冲突时与文件负责人协调后解决，重新运行测试再 push。

<a id="submission"></a>

## 5. 生成独立工程与复现课程包

在仓库根目录执行以下命令。第一步生成 Boot 和 TinyOS。第二步创建 50 MHz UART 工程，设计顶层为 `basys3_top`，仿真顶层为 `tb_top`。脚本只建工程，不执行综合、生成位流或连接板卡。

```sh
python3 scripts/build_system.py
vivado -mode batch -source fpga/scripts/create_submission.tcl
```

[提交脚本](../fpga/scripts/create_submission.tcl)固定输出到 `build/submit/`，保留原有 `build/vivado/`。若提交目录已经存在且非空，脚本会停止。要并存多版，请在未打开工程的 Vivado Tcl Console 中进入仓库根目录，改用下列命令并指定新的空目录。

```tcl
set use_project_copy 1
set project_output_dir [file normalize build/submit_v2]
set use_uart_boot 1
set use_basys3_50mhz 1
set use_custom_program 0
source fpga/scripts/create_project.tcl
unset project_output_dir
```

| `risc_cpu.srcs/` 下的目录 | 工程内容 |
|---|---|
| `sources_1/rtl/` | 按流水级保留 RTL 及 `include/` 头文件 |
| `sources_1/fpga/` | 50 MHz 模式的 `basys3_top.v` |
| `sources_1/mem/` | 所有配置都含 `init_test.mem`、`prog.mem`。UART 增加 `boot_rom.mem`、`boot_dmem.mem`，固定自选程序增加 `imem.mem`、`dmem.mem` |
| `sim_1/tb/` | 递归收集的测试台和头文件 |
| `constrs_1/` | Basys3 约束 `basys3.xdc` |

脚本将十六进制镜像原样复制为 Vivado 识别的 `.mem` 文件，注册到设计源。设计和仿真都定义 `PROJECT_MEM`，由 Vivado 将文件提供给综合和 XSim，`$readmemh` 只使用文件名。脚本还会检查文件和包含目录是否都在工程内。

1. 关闭工程，把 `risc_cpu.xpr` 和整个 `risc_cpu.srcs/` 放在同一个 `risc_cpu/` 目录内。无需携带 `.runs`、`.cache`、`.sim`、日志或以前备份的工程。
2. 在仓库以外的短路径打开副本，依次把 `tb_bram`、`tb_soc`、`tb_top` 设为仿真顶层并 Run All，核对 `TB PASS`。最后保留 `tb_top`。从该副本生成位流，检查综合日志中两份 Boot 文件均读取成功，并核对布线后时序。
3. UART 位流内只固化 Boot。要演示 TinyOS，在 `risc_cpu/demo/` 下按仓库相对路径放入 `build/system/tinyos.elf`、`uart.cmd`、`scripts/` 和 `software/`。可另附第 2 步生成的 `basys3_top.bit`。在 Hardware Manager 中选择这份位流，然后在 `demo/` 执行 `.\uart.cmd COM12 download`（替换端口）。`program_uart.tcl` 固定读取 `build/vivado` 的位流。只更换兼容的系统 ELF 或在线应用时无需重建硬件。
4. 课程包将手册放在 `risc_cpu/` 内，位流放在 `risc_cpu/demo/basys3_top.bit`。从仓库构建时，工程脚本只生成工程文件，不会自动组装课程包。

### 两种目录下的操作入口

| 操作 | GitHub 工作副本 | 已解压的课程包 |
| --- | --- | --- |
| Vivado 打开独立工程 | 生成后打开 `build/submit/risc_cpu.xpr` | `risc_cpu/risc_cpu.xpr` |
| 运行串口与仿真脚本 | 仓库根目录 | `risc_cpu/demo/` |
| 修改硬件设计 | 改 `rtl/` 和 `tb/` 后重建副本 | Vivado 直接读取 `risc_cpu/risc_cpu.srcs/`，脚本读取 `demo/rtl/` 和 `demo/tb/` |
| 查阅手册 | [TinyOS Live 用户手册](UserManual.md) | `risc_cpu/TinyOS-Live-v1.5-RV32IM-使用手册.pdf` |

课程包的 `demo/` 同时保留了 `fpga/`、`tests/` 和 `docs/LiveC.md`。命令行与 Vivado 工程使用的源码副本不会自动同步。
