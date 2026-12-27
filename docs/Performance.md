# Performance — 性能基准与 BPU 对比

本文记录 2026-12-23 版本（`risc-cpu-main.zip`）的轻量性能验证流程与一次实测结果。
RTL 未改动；新增/修改的是 `tests/isa/isa_soc.v` 的统计计数器、`scripts/run_isa.py --bpu/--sim xsim`、
`scripts/run_perf.py` 与四个基准程序。功能回归仍以 [Programs.md](Programs.md) 为准。

2026-12-23 专项报告见 [RV32IM_性能验证报告_2026-12-23.docx](evidence/perf-2026-12-23/RV32IM_性能验证报告_2026-12-23.docx) /
[RV32IM_性能验证报告_2026-12-23.pdf](evidence/perf-2026-12-23/RV32IM_性能验证报告_2026-12-23.pdf)。

## 1. 实验矩阵

主对比与 [Development.md §5](Development.md) 一致：

| 配置 | `ENABLE_FORWARDING` | `BPU_MODE` | 说明 |
|---|---:|---:|---|
| Baseline | 1 | 0 | 静态不跳转（predict-not-taken） |
| Optimized | 1 | 2 | 64 项 BTB + 2-bit BHT |
| 可选 | 1 | 1 | 64 项 BTB + 1-bit BHT |
| 可选 | 0 | 0 | 关闭前递，需要额外的 RAW 停顿回归 |

四个基准程序（`tests/c/`，均由 `main` 返回 0 后由 `start.S` 执行 `EBREAK`）：

| 程序 | 类型 | 说明 |
|---|---|---|
| [bench_dep.c](../tests/c/bench_dep.c) | 数据依赖链 | 300 次连续 ALU 依赖，结果写 `volatile` |
| [bench_branch.c](../tests/c/bench_branch.c) | 分支/循环 | 240 次外层循环 + 数据相关 if/else 链 |
| [bench_mem.c](../tests/c/bench_mem.c) | Load/Store | 256 字数组写、双向读、求和 |
| [bench_mix.c](../tests/c/bench_mix.c) | 综合计算 | xorshift 生成 64 个数后插入排序 |

`run_perf.py` 对同一程序只编译一次镜像，随后用同一份 `imem.hex`/`dmem.hex` 跑不同 BPU 配置，
镜像 SHA-256 记录在 CSV 中；每次运行都要求 `TB PASS` 且 `a0` 与预期一致。

## 2. 运行方式

需要：Python 3.9+、裸机 RISC-V GCC（本次使用 xPack `riscv-none-elf-gcc 14.2.0-3`）、
一个仿真器：Icarus Verilog 或 Vivado 2019.1 XSim（`xvlog`/`xelab`/`xsim`）。

```bash
cd risc-cpu-main

# 默认：Baseline + Optimized，四个基准；自动优先用 iverilog，否则用 xsim
python3 scripts/run_perf.py

# 指定 XSim（不需要 Icarus Verilog；从 Vivado 命令 shell 或 PATH 中有 Vivado bin）
python3 scripts/run_perf.py --sim xsim --bpus 0,2

# 可选：加上 1-bit 对照、关闭前递对照
python3 scripts/run_perf.py --sim xsim --bpus 0,1,2

# 其他程序（返回 A0 必须匹配）
python3 scripts/run_perf.py --sim xsim --programs data,hazards --bpus 0,2
```

GCC 不在 PATH 中时设置：

```powershell
$env:RISCV_GCC = "C:\path\to\riscv-none-elf-gcc.exe"
```

要新增基准，在 `scripts/run_perf.py` 的 `BENCHMARKS` 中加入
`"name": ("tests/c/name.c", 返回值)`，让 `main` 返回该固定值即可。

或者直接用现有回归脚本选择 BPU 配置（支持 Icarus、Verilator 与 Vivado XSim）：

```bash
python3 scripts/run_isa.py --suite local --bpu 2
python3 scripts/run_isa.py --sim xsim --suite local --bpu 2
python3 scripts/run_isa.py --sim xsim --suite local --bpu 2 --wave
```

输出：

- `build/perf/results.csv`：每个 (配置, 程序) 一行，含周期、退休、CPI、预测统计、停顿分类、镜像哈希；
- `build/perf/results.json`：同内容，便于后续处理；
- `build/perf/sim_bpuN/`：仿真编译日志与快照。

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

- 四个基准的退休指令数在两种配置下完全相同，说明结果一致、只是取指路径变快；
- 静态不跳转对循环后向分支几乎每拍都误判，因此 Baseline 的 CPI 约 1.22–1.28；
- BTB + 2-bit BHT 学到循环/分支目标后，CPI 降到约 1.00–1.09，重定向减少 63%–99%；
- `bench_branch` 的 2-bit 预测仍受数据相关分支影响，准确率 82%，是四个程序中最需要进一步分析的。

原始结果文件：[perf_results_2026-12-23.csv](evidence/perf-2026-12-23/perf_results_2026-12-23.csv)、
[perf_results_2026-12-23.json](evidence/perf-2026-12-23/perf_results_2026-12-23.json)（由 `build/perf/results.*` 复制）。

这些数字与编译器版本、优化选项、程序镜像有关；重跑时请保留 `results.csv` 中的镜像哈希和 GCC 版本。
结果不代表整机任务性能，只是微架构级对比。

## 5. FPGA 资源与时序

性能对比还应包含同器件、同约束下的资源与时序。当前基线见 [Timing.md §8](Timing.md):
`basys3_top` 50 MHz、双镜像 + `sort_demo` 配置 WNS +4.038 ns、LUT/FF/BRAM/DSP = 1869/1767/6/0；
100 MHz 直连 `soc_top` 当前不收敛（WNS −3.867 ns），不作为当前基线。

步骤：

1. 先构建要用的程序镜像（`build/program/imem.hex`、`dmem.hex`）；
2. Vivado Tcl Console 从仓库根目录执行：

```tcl
set use_basys3_50mhz 1
set use_custom_program 1
source fpga/scripts/create_project.tcl
```

3. 打开 `build/vivado/risc_cpu.xpr`，Run Synthesis / Implementation；
4. `open_run impl_1` 后执行 `report_timing_summary` 与 `report_utilization`；
5. 对比 `BPU_MODE=2` 时，在 `fpga/basys3_top.v` 的 `soc_top` 实例上增加 `.BPU_MODE(2)`
   （或先给该文件加参数再覆盖），移走旧 `build/vivado` 后重新建工程并实现。

注意：`create_project.tcl` 不会自动跑综合；100 MHz 的 `soc_top` 违例是已知问题；
`BPU_MODE=2` 会额外占用 BTB/BHT 存储，资源需要重新测量，不能直接沿用 Baseline 的数字。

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

`run_isa.py` 已支持 `--sim xsim`：每个寄存器/扩展组合只编译一次快照，逐用例在各自目录运行；
`expected`、`smoke`、`check_io`、`trace_wb`、`wave` 在 XSim 下改为同名 flag 文件触发，
避免 2019.1 的 plusarg 兼容问题。回归使用上游 riscv-tests `61d7d48` 与本地/随机用例：

```bash
python3 scripts/run_isa.py --sim xsim --suite all --bpu 2 \
  --upstream build/riscv-tests/riscv-tests-61d7d4863db26c864aeeb84c8381b614b762085e
```

结果：**60 PASS / 2 SKIP**——`rv32ui` 41/2、`rv32um` 8/0、本地（smoke/data/hazards）3/0、
随机 8/0。两条跳过项与 Programs.md 一致（`fence_i`、`ma_data`）。
原始结果：[perf_isa_bpu2_xsim.json](evidence/perf-2026-12-23/perf_isa_bpu2_xsim.json)、
[perf_isa_bpu2_xsim.txt](evidence/perf-2026-12-23/perf_isa_bpu2_xsim.txt)。
