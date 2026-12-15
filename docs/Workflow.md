# FPGA 工程与三人 Git 协作指南

## 1. 统一开发环境

- 板卡：Digilent Basys3，器件 `xc7a35tcpg236-1`，板载输入时钟 100 MHz。
- Vivado：建议先统一为 2019.1（现有使用版本；三人确认后可共同调整）。安装时选择 Artix-7 器件支持。不要求安装额外的 board files。
- Git 仓库是源码唯一来源；不要勾选 Copy sources into project，不要在生成的工程目录内修改 RTL。
- Vivado 的工程文件与中间产物放在本地 `build/vivado/`，由 Git 忽略；不提交 .xpr、缓存及日常 bitstream。
- RTL、头文件、XDC、Tcl、TB、测试程序和可复现所需的初始化镜像必须进入版本控制；后续增加的 IP、内存镜像须显式补充生成/导入规则。

## 2. 首次创建工程（每人执行一次）

在终端进入自己的仓库目录：

```bash
git clone https://github.com/sjy0630/risc-cpu.git
cd risc-cpu
```

已有 clone 的成员无需重新 clone，只需在当前仓库执行 `git pull --ff-only`（先提交或妥善保存本地改动）。

打开 Vivado，先关闭旧工程，在 Tcl Console 执行（替换为你的真实路径）：

```tcl
cd {D:/Projects/risc-cpu}
source fpga/scripts/create_project.tcl
```

也可在已配置 Vivado 的命令行、仓库根目录执行：

```bash
vivado -mode batch -source fpga/scripts/create_project.tcl
```

工程生成于 `build/vivado/risc_cpu.xpr`。GUI 模式可直接继续使用；batch 模式结束后打开该 xpr。脚本会递归导入 rtl/ 中 Verilog/SystemVerilog 源文件及头文件、设置 include 路径，导入 Basys3 XDC，默认将 soc_top 设为设计顶层，并将 `tb/` 各级子目录的测试台递归加入 `sim_1`。默认仿真顶层为 `tb_top`，可在 Simulation Sources 中右键选择其他测试台并设为顶层。脚本不执行综合或实现，不覆盖已有工程。板上演示建议选择 50 MHz 版本。输入引脚仍接 Basys3 的 100 MHz 振荡器，`basys3_top` 用 MMCM 生成系统时钟。创建工程前在 Tcl Console 中执行下列两行。

```tcl
set use_basys3_50mhz 1
source fpga/scripts/create_project.tcl
```

原 `soc_top` 仍然可以直接仿真。若当前会话设置过上面的变量，用 `set use_basys3_50mhz 0` 恢复直连时钟选项。确认具体综合顶层后再看时序报告。迁移到按流水级分目录的版本时需刷新文件清单，移除原先平铺的测试台引用和旧的 frontend、backend 路径，避免重复定义。测试分组及命令见[测试台索引](../tb/README.md)。

## 3. 日常同步与新增文件

- 修改已有 RTL：直接在 clone 内编辑、保存、测试；Vivado 引用原文件。
- 拉取同名文件的更新：git pull 后 Vivado 使用新内容，重新运行所需仿真/综合。
- 新增或删除 RTL、TB、约束：Vivado 不保证自动更新源文件清单。少量变化可在 GUI 中 Add/Remove Sources（不复制、不删除 Git 源文件）；更推荐关闭工程后，将生成的 build/vivado 整体移到仓库之外，再运行创建脚本。移走前保留有价值的波形、日志及 GUI 中尚未固化的设置。
- 切换 Git 分支：先保存并关闭工程及仿真，再切换；源文件清单变化时重建项目。各成员不要同时用同一份本地 checkout 开不同分支的工程。
- 共享设置必须落实到 Tcl/XDC/源码并提交，而不是只保存在本机 xpr。当前脚本只负责工程建立，综合/实现自动化留到 M2。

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
