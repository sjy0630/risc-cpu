# FPGA 工程与三人 Git 协作指南

> 复现运行时加载请使用 `main` 和[部署步骤](LiveC.md#deploy)。下方默认工程的固定镜像选项不能启动 TinyOS Live。

## 1. 统一开发环境

- 板卡：Digilent Basys3，器件 `xc7a35tcpg236-1`，板载输入时钟 100 MHz。
- Vivado：建议先统一为 2019.1（现有使用版本；三人确认后可共同调整）。安装时选择 Artix-7 器件支持。不要求安装额外的 board files。
- Git 仓库是源码唯一来源；不要勾选 Copy sources into project，不要在生成的工程目录内修改 RTL。
- Vivado 的工程文件与中间产物放在本地 `build/vivado/`，由 Git 忽略；不提交 .xpr、缓存及日常 bitstream。
- 默认演示镜像、测试源程序和生成脚本进入版本控制。自定义程序的 ELF 和镜像由脚本生成到 `build/program/`，不提交中间产物。

## 2. 首次创建工程（每人执行一次）

在终端进入自己的仓库目录：

```bash
git clone https://github.com/sjy0630/risc-cpu.git
cd risc-cpu
```

已有仓库的成员请先保存本地改动。在 `main` 上执行 `git pull --ff-only origin main`。若之前仅克隆旧分支，见[切换到主线](LiveC.md#deploy)。

打开 Vivado，先关闭旧工程，在 Tcl Console 执行（替换为你的真实路径）：

```tcl
cd {D:/Projects/risc-cpu}
set use_custom_program 0
set use_basys3_50mhz 0
source fpga/scripts/create_project.tcl
```

也可在已配置 Vivado 的命令行、仓库根目录执行：

```bash
vivado -mode batch -source fpga/scripts/create_project.tcl
```

工程生成于 `build/vivado/risc_cpu.xpr`。GUI 模式可直接继续使用；batch 模式结束后打开该 xpr。脚本会递归导入 rtl/ 中 Verilog/SystemVerilog 源文件及头文件、设置 include 路径，导入 Basys3 XDC，默认将 soc_top 设为设计顶层，并将 `tb/` 各级子目录的测试台递归加入 `sim_1`。默认仿真顶层为 `tb_top`，可在 Simulation Sources 中右键选择其他测试台并设为顶层。脚本不执行综合或实现，不覆盖已有工程。默认直连 100 MHz，历史实现结果见 [Timing.md](Timing.md)。如需更宽松的时钟周期，可选 50 MHz。输入引脚仍接 Basys3 的 100 MHz 振荡器，`basys3_top` 用 MMCM 生成系统时钟。创建工程前在 Tcl Console 中执行下列两行。

```tcl
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

原 `soc_top` 仍然可以直接仿真。若当前会话设置过上面的变量，用 `set use_basys3_50mhz 0` 恢复直连时钟选项。确认具体综合顶层后再看时序报告。迁移到按流水级分目录的版本时需刷新文件清单，移除原先平铺的测试台引用和旧的 frontend、backend 路径，避免重复定义。测试分组及命令见[测试台索引](../tb/README.md)。

### 2.1 切换到 C 或汇编程序

1. 按 [Programs.md](Programs.md) 构建和仿真，例如在仓库根目录执行 `python3 scripts/build_program.py data`。应生成 `build/program/imem.hex` 和 `build/program/dmem.hex`。
2. 首次切换到自定义镜像模式时，按下节说明保留并移走旧的 `build/vivado`，保留 `build/program`。从仓库根目录在 Vivado Tcl Console 执行以下命令。

```tcl
set use_custom_program 1
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

3. 工程脚本检查两份镜像并设置 `CUSTOM_PROGRAM`。同一模式换程序时重新构建镜像，重置综合运行并重新综合、实现、检查时序和生成 bitstream。仅替换 hex 文件不会更新已烧录的 FPGA。回到默认模式时将 `use_custom_program` 设为 0 并重建工程。

自定义程序沿用默认 RV32I 参数。归档时另行核对 `build/program/` 两个镜像和相对路径，保留源程序及构建命令。Vivado GUI 默认的 `tb_soc` 固定验证拨码开关演示，验证自定义镜像使用 `run_isa.py --program-expected`。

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

- 修改已有 RTL：直接在 clone 内编辑、保存、测试；Vivado 引用原文件。
- 拉取同名文件的更新：git pull 后 Vivado 使用新内容，重新运行所需仿真/综合。
- 新增或删除 RTL、TB、约束：Vivado 不保证自动更新源文件清单。少量变化可在 GUI 中 Add/Remove Sources（不复制、不删除 Git 源文件）；更推荐关闭工程后，将生成的 build/vivado 整体移到仓库之外，再运行创建脚本。移走前保留有价值的波形、日志及 GUI 中尚未固化的设置。
- 切换 Git 分支：先保存并关闭工程及仿真，再切换；源文件清单变化时重建项目。各成员不要同时用同一份本地 checkout 开不同分支的工程。
- 共享设置必须落实到 Tcl/XDC/源码并提交，而不是只保存在本机 xpr。当前脚本只建立工程，综合与实现需另行执行。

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

## 5. 测试与最终交付

先模块 TB、再整核仿真、最后 FPGA 综合/实现与上板。记录版本、配置、测试命令和结果。不把 Vivado GUI 状态当作唯一的测试依据。

课程最终交付时固定 Git commit/tag（例如 v1.0），从干净 checkout 重建工程并完成验收。使用 Vivado File → Archive Project 归档，检查 RTL、头文件、XDC、TB、初始化文件均包含；必要时将引用源文件复制进专用交付工程。按课程要求整理工程及实验报告。务必在另一个路径（最好另一台电脑）解压、打开并重新综合，确认不依赖开发者原来的绝对路径。日常 Git 仓库不提交这些生成文件。
