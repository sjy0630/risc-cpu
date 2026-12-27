# Performance — 性能基准与 BPU 对比

第 1–3 节说明如何在当前仓库复现分支预测实验。第 4–6 节保留 2026-12-23 的测试数据和实现记录。功能回归见 [Programs.md](Programs.md)。

2026-12-23 专项报告见 [RV32IM_性能验证报告_2026-12-23.docx](evidence/perf-2026-12-23/RV32IM_性能验证报告_2026-12-23.docx) /
[RV32IM_性能验证报告_2026-12-23.pdf](evidence/perf-2026-12-23/RV32IM_性能验证报告_2026-12-23.pdf)。

## 1. 实验矩阵

[性能脚本](../scripts/run_perf.py)固定开启前递，关闭 M 扩展和 CSR。每个基准只编译一次，各组共用相同的指令和数据镜像。对照实验包含以下三种配置。

| 配置 | `ENABLE_FORWARDING` | `BPU_MODE` | 说明 |
|---|---:|---:|---|
| Baseline | 1 | 0 | 静态不跳转（predict-not-taken） |
| Optimized | 1 | 2 | 64 项 BTB + 2-bit BHT |
| 1-bit 对照 | 1 | 1 | 64 项 BTB + 1-bit BHT |

若要验证关闭前递后的数据相关停顿，在配置好 Vivado 的仓库根目录运行 `python scripts/run_sim.py tb_top`。[整核测试台](../tb/core/tb_top.v) 的 `no_fwd` 实例设置了 `FWD=0`、`BPU=0`。四种配置都通过时，`build/sim/tb_top.run.log` 中会出现 `TB PASS (4 CPU configurations)`。这项功能测试单独统计。

四个基准程序（`tests/c/`，均由 `main` 返回 0 后由 `start.S` 执行 `EBREAK`）：

| 程序 | 类型 | 说明 |
|---|---|---|
| [bench_dep.c](../tests/c/bench_dep.c) | 数据依赖链 | 300 次连续 ALU 依赖，结果写 `volatile` |
| [bench_branch.c](../tests/c/bench_branch.c) | 分支/循环 | 240 次外层循环 + 数据相关 if/else 链 |
| [bench_mem.c](../tests/c/bench_mem.c) | Load/Store | 256 字数组写、双向读、求和 |
| [bench_mix.c](../tests/c/bench_mix.c) | 综合计算 | xorshift 生成 64 个数后插入排序 |

CSV 的 `imem_sha` 和 `dmem_sha` 分别记录两份镜像 SHA-256 的前 12 个十六进制字符。每次运行都要求 `TB PASS` 且 `a0` 与预期一致。

## 2. 运行方式

在仓库根目录运行下列命令。需要 Python 3.9 或更高版本、裸机 RISC-V GCC 和 Icarus Verilog 或 Vivado 2019.1 XSim。使用 XSim 时请确保命令行能找到 `xvlog`、`xelab` 和 `xsim`。

```bash
# 默认比较静态和 2 位预测，优先使用 Icarus Verilog
python3 scripts/run_perf.py

# 指定 XSim（不需要 Icarus Verilog；从 Vivado 命令 shell 或 PATH 中有 Vivado bin）
python3 scripts/run_perf.py --sim xsim --bpus 0,2

# 三组预测对照，全程开启前递
python3 scripts/run_perf.py --sim xsim --bpus 0,1,2

# 其他程序（返回 A0 必须匹配）
python3 scripts/run_perf.py --sim xsim --programs data,hazards --bpus 0,2
```

`run_perf.py` 将结果写到 `build/perf/results.csv` 和 `build/perf/results.json`，每次运行都会覆盖这两份文件。各预测模式的编译日志与快照位于 `build/perf/sim_bpuN/`，其中 `N` 取 0、1 或 2。

若 GCC 不在 PATH 中，可在 PowerShell 中指定编译器路径。

```powershell
$env:RISCV_GCC = "C:\path\to\riscv-none-elf-gcc.exe"
```

要新增基准，在 `scripts/run_perf.py` 的 `BENCHMARKS` 中加入
`"name": ("tests/c/name.c", 返回值)`，让 `main` 返回该固定值即可。

如需验证程序功能，可另用 `run_isa.py` 选择 BPU 配置。它支持 Icarus、Verilator 与 Vivado XSim，结果写入 `build/isa/results.json`。

```bash
python3 scripts/run_isa.py --suite local --bpu 2
python3 scripts/run_isa.py --sim xsim --suite local --bpu 2
python3 scripts/run_isa.py --sim xsim --suite local --bpu 2 --wave
```

### 同镜像预测对比

下表记录三个预测模式下的周期数。最后一列按静态预测的周期数计算降幅。第 4 节使用更早的程序镜像，数据分开列出。

| 程序 | 静态 | 1 位 | 2 位 | 2 位相对静态的降幅 |
| --- | ---: | ---: | ---: | ---: |
| `bench_dep` | 3,340 | 2,746 | 2,746 | 17.78% |
| `bench_branch` | 4,330 | 3,854 | 3,798 | 12.29% |
| `bench_mem` | 7,979 | 6,455 | 6,455 | 19.10% |
| `bench_mix` | 12,226 | 9,790 | 9,692 | 20.73% |

## 3. 统计口径

- `cycles`：复位释放到 `halt` 之间，`dut.rst_n && !dut.u_cpu.halt` 的周期数；
- `retired`：`debug_wb_valid` 有效的普通退休指令数（不含 ECALL、气泡、停机标记）；
- `CPI = cycles / retired`；
- `ctrl`：已结算的 `branch`/`JAL`/`JALR` 数（`ex_bpu_update_en` 为高）；
- `pred_ok`：上述指令中 `ex_redirect_en` 为低的次数；预测准确率 = `pred_ok / ctrl`；
- `redirects`：`ex_redirect_en` 的次数；本组基准没有 ECALL/MRET，所以即控制流重定向数；
- `stalls`：`stall_id` 周期总数，按 hazard_unit 优先级分类为 `stall_md`（M 等待）、
  `stall_sys`（系统串行化）、`stall_struct`（单端口冲突）、`stall_raw`（RAW/Load-Use）；
- `a0_ok`：`a0` 是否等于预期返回值（基准均为 0）。

## 4. 2026-12-23 实测结果

环境：Windows，Python 3.12，xPack `riscv-none-elf-gcc 14.2.0-3`，Vivado 2019.1 XSim，
`ENABLE_FORWARDING=1`，四个基准均 `PASS`，`a0=0`。同一程序的 `imem.hex`/`dmem.hex` 在两种配置间一致
（哈希见 `build/perf/results.csv`）。

| 程序 | 配置 | cycles | retired | CPI | 预测准确率 | redirects | 相对 Baseline 周期减少 |
|---|---|---:|---:|---:|---:|---:|---:|
| bench_dep | Baseline | 3341 | 2728 | 1.2247 | 0.98% | 303 | — |
| bench_dep | Optimized | 2747 | 2728 | 1.0070 | 98.04% | 6 | 17.8% |
| bench_branch | Baseline | 4331 | 3477 | 1.2456 | 51.71% | 423 | — |
| bench_branch | Optimized | 3799 | 3477 | 1.0926 | 82.08% | 157 | 12.3% |
| bench_mem | Baseline | 7979 | 6431 | 1.2407 | 25.32% | 770 | — |
| bench_mem | Optimized | 6455 | 6431 | 1.0037 | 99.22% | 8 | 19.1% |
| bench_mix | Baseline | 12198 | 9521 | 1.2812 | 46.43% | 1335 | — |
| bench_mix | Optimized | 9678 | 9521 | 1.0165 | 96.99% | 75 | 20.7% |

观察：

- 每个基准在两种配置下的退休指令数相同，返回值检查均通过。四个程序固定返回 0，该检查不覆盖全部中间计算结果。
- 静态不跳转会误判实际跳转的循环回边。四个基准的基线 CPI 约为 1.22–1.28。
- 启用 BTB 和 2 位预测后，CPI 降至约 1.00–1.09，重定向次数减少约 63%–99%。
- `bench_branch` 的 2-bit 预测仍受数据相关分支影响，准确率 82%，是四个程序中最需要进一步分析的。

原始结果文件：[perf_results_2026-12-23.csv](evidence/perf-2026-12-23/perf_results_2026-12-23.csv)、
[perf_results_2026-12-23.json](evidence/perf-2026-12-23/perf_results_2026-12-23.json)（由 `build/perf/results.*` 复制）。

这些数字与编译器版本、优化选项、程序镜像有关；重跑时请保留 `results.csv` 中的镜像哈希和 GCC 版本。
结果不代表整机任务性能，只是微架构级对比。

## 5. FPGA 资源与时序

[当前串口版](Timing.md#uart-final)以 50 MHz 运行，已约束的内部路径 WNS 为 +1.559 ns，WHS 为 +0.035 ns。[早期排序实验](Timing.md#sort-timing)使用 `sort_demo` 双镜像，50 MHz 下 WNS 为 +4.038 ns，100 MHz 直连时为 −3.867 ns。这两组数据对应不同的硬件和程序。

复现下节的 `bench_mix` 固定镜像对照时，保持器件、时钟、约束和程序一致，只改变分支预测模式。

1. 在仓库根目录执行 `python3 scripts/build_program.py tests/c/bench_mix.c`。两次建工程都使用这次生成的 `build/program/imem.hex` 和 `dmem.hex`。
2. 在 Vivado Tcl Console 中进入仓库根目录，使用空的输出目录创建独立工程。第一次用 `build/perf_bpu0`，关闭工程后将目录名换成 `build/perf_bpu2` 再执行一次。

```tcl
set use_project_copy 1
set project_output_dir [file normalize build/perf_bpu0]
set use_uart_boot 0
set use_basys3_50mhz 1
set use_custom_program 1
source fpga/scripts/create_project.tcl
unset project_output_dir
```

3. 第一个工程保留默认值。第二个工程只编辑副本 `build/perf_bpu2/risc_cpu.srcs/sources_1/fpga/basys3_top.v`，在 `UART_BOOT` 条件的 `else` 分支将 `CFG_BPU_MODE` 从 `0` 改为 `2`。[板级顶层](../fpga/basys3_top.v)已通过 `.BPU_MODE(CFG_BPU_MODE)` 传参，保持这处连接和 UART 分支原样。
4. 两个工程分别执行综合和实现。各自打开布线后的设计，运行 `report_timing_summary` 和 `report_utilization`，比较 WNS、WHS 和资源占用。下表记录的是 2026-12-23 的非工程流程结果，使用当前 RTL 和工程流程时请记录本次实测值。

### 5.1 2026-12-23 实测（bench_mix，50 MHz basys3_top）

环境与口径：Vivado 2019.1，`xc7a35tcpg236-1`，50 MHz `basys3_top`（20 ns），
`CUSTOM_PROGRAM` + 同一份 `bench_mix` 镜像；Baseline/Optimized 除 `BPU_MODE` 外完全相同。
本机工程模式批处理遇到参考源自动禁用（AutoDisabled），因此改用等价的非工程流程
（`read_verilog` / `read_xdc` / `synth_design` / `opt_design` / `place_design` / `route_design`），
RTL、XDC、顶层和参数不变。

| 配置 | LUT | FF | BRAM | DSP | WNS (ns) | TNS (ns) | WHS (ns) | THS (ns) | WPWS (ns) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline（BPU=0） | 1858 | 1768 | 6 | 0 | +4.800 | 0.000 | +0.043 | 0.000 | 3.000 |
| Optimized（BPU=2） | 3747 | 5648 | 6 | 0 | +2.362 | 0.000 | +0.073 | 0.000 | 3.000 |

- 两版均在 50 MHz 下满足建立/保持时间（TNS = THS = 0），并已由 `write_bitstream` 生成 bitstream；
- BPU=2 的 LUT 约翻倍、FF 约增至 3.2 倍，BRAM/DSP 不变；WNS 余量由 +4.800 ns 降至 +2.362 ns；
- Timing.md 的历史基线（1869/1767/6/0、WNS +4.038 ns）使用不同程序镜像且为单次实现，
  绝对数值会有差异；比较 BPU 收益时应使用同一批镜像和流程。

## 6. 2026-12-23 完整指令回归（XSim，BPU=2）

`run_isa.py` 在一次运行中为开启和关闭 M 扩展的配置分别编译快照，供同组用例复用。XSim 通过标志文件接收测试参数。回归使用上游 riscv-tests `61d7d48`、本地程序和随机用例。

```bash
python3 scripts/run_isa.py --sim xsim --suite all --bpu 2
```

脚本首次运行时用 Git 获取指定版本。已有同版本源码时可追加 `--upstream <riscv-tests 根目录>`。

该次记录为 **60 PASS / 2 SKIP**，其中 `rv32ui` 41/2、`rv32um` 8/0、本地（smoke/data/hazards）3/0、
随机 8/0。两条跳过项与 Programs.md 一致（`fence_i`、`ma_data`）。
原始结果：[perf_isa_bpu2_xsim.json](evidence/perf-2026-12-23/perf_isa_bpu2_xsim.json)、
[perf_isa_bpu2_xsim.txt](evidence/perf-2026-12-23/perf_isa_bpu2_xsim.txt)。
