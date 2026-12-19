# 裸机程序和指令回归

以下命令从仓库根目录执行。程序回归使用 [真实 SoC](../rtl/soc/soc_top.v) 的同步 ROM、单端口 RAM 和 MMIO，每个用例单独启动仿真。原有 13 个测试台仍用 [run_sim.py](../scripts/run_sim.py) 运行。

## 1. 从一个 C 程序开始

Ubuntu 24.04 或 WSL 下安装 Python 3.9+、Git、裸机 GCC 和 Icarus Verilog。

```sh
sudo apt-get install python3 git gcc-riscv64-unknown-elf iverilog
python3 scripts/build_program.py data
python3 scripts/run_isa.py --program-expected 42
```

[数据示例](../tests/c/data.c) 从有初值的变量取下标 3，读出常量表的第 4 项 9，加 33 后写入 LED 和数码管，并以 42 返回。成功时出现 `PASS program`。完整回归里的 `data` 还会检查 LED 和数码管寄存器是否均为 `0x002A`。

[构建脚本](../scripts/build_program.py) 默认使用 RV32I、ILP32、无标准库、关闭链接松弛和小数据区优化。可通过环境变量 `RISCV_GCC` 指定交叉 GCC 可执行文件。普通源文件实现 `main`，由 [start.S](../tests/asm/start.S) 设栈、清零 .bss、调用 main，返回后执行 EBREAK。若自行定义 `_start`，加 `--standalone`。不带运行库的程序需避免依赖 printf、动态分配或编译器的乘除辅助函数。

| 目的 | 命令 |
|---|---|
| 构建自己的 C 程序 | `python3 scripts/build_program.py path/to/main.c` |
| 构建汇编程序 | `python3 scripts/build_program.py tests/asm/hazards.S` |
| 验证上述汇编返回 48 并记录波形 | `python3 scripts/run_isa.py --program-expected 48 --wave` |
| 构建汇编签名测试 | `python3 scripts/build_program.py smoke` |
| 重新生成拨码开关演示 | `python3 scripts/build_program.py demo` |

`--program-expected` 核对 EBREAK 前实际写回的 a0，可用十进制或 0x 前缀。它适用于有返回值的程序。常驻循环 demo 使用 `tb_soc`，smoke 的内存签名用 `--suite local` 检查。

## 2. 两份镜像如何装载

每次成功构建会更新 `build/program/program.elf`、`imem.hex`、`dmem.hex`。回归使用单独的 `build/isa/`，不修改板级镜像。默认演示仍取自 [prog.hex](../tests/mem/prog.hex)。失败的重建会清除上次的板级构建产物，避免误用旧程序。

| 区域 | 字节地址 | 文件与内容 |
|---|---|---|
| 指令 ROM | 0x0000–0x1FFF | imem.hex，2048 字，入口 0，未用处填 00000013 |
| 数据 RAM 低半区 | 0x0000–0x1FFF | dmem.hex 的前 2048 字，默认留给显式访存和实验 |
| 数据 RAM 高半区 | 0x2000–0x3FFF | 同一个 dmem.hex 的后 2048 字，放 .rodata、.data、.bss 和向下增长的栈 |
| MMIO | 0x40000000–0x4000000F | 开关、按键、LED、数码管，不进入镜像 |

两块存储器物理独立。每行一个小端 32 位字的 8 位十六进制表示，无地址前缀。DMEM 以字节地址 0 为基址，因此地址 0x2000 的数据应出现在文件第 2049 行。脚本按 ELF 节的虚拟地址放置内容，未使用的数据字节补零。[链接脚本](../tests/ld/link.ld) 预留至少 256 B 栈，初始 sp 为 0x4000。静态容量检查不能检测运行时栈溢出。

板级切换见 [Workflow.md](Workflow.md)。初始化发生在配置 FPGA 或启动仿真时。按下复位键会重新执行启动代码并清 .bss，已经改写的 .data 不会自动从文件恢复。需要完全恢复初值时重新配置 FPGA 或重新启动仿真。

## 3. 自动回归

```sh
python3 scripts/run_isa.py
python3 scripts/run_isa.py --suite rv32ui
python3 scripts/run_isa.py --suite rv32um
python3 scripts/run_isa.py --suite local --wave
python3 scripts/run_isa.py --suite random --sim verilator
```

默认使用 Icarus Verilog。最后一条只需要 Python、Verilator 5、make 和 C++ 编译器。首次使用上游套件会在 build/isa 下拉取 [riscv-tests 61d7d48](https://github.com/riscv-software-src/riscv-tests/tree/61d7d4863db26c864aeeb84c8381b614b762085e/isa)。离线可用 `--upstream /path/to/riscv-tests` 指向已有仓库根目录，指定副本的版本由使用者负责。上游源码和 scalar 宏保持原样，[适配头](../tests/isa/riscv_test.h) 提供复位入口和停机约定。静态预测、开启前递、关闭 CSR，仅 rv32um 打开 M。

[自动回归记录](https://github.com/sjy0630/risc-cpu/actions/runs/49749595522) 使用 Ubuntu 24.04、RISC-V GCC 13.2 和 Icarus Verilog。

| 组别 | 通过 | 跳过 | 检查内容 |
|---|---:|---:|---|
| rv32ui | 41 | 2 | 整数、跳转、访存、FENCE 等上游程序 |
| rv32um | 8 | 0 | 全部八种乘除法指令 |
| 本地定向 | 3 | 0 | smoke 在 0x3004 写入 0x12345684，data 返回 42，hazards 返回 48 |
| 随机依赖 | 8 | 0 | 种子 0 到 7，每组 256 条指令，逐次比较写回 PC、rd、数据 |
| 合计 | 60 | 2 | 失败 0，超时 0 |

- `fence_i` 依赖 Zifencei 和自修改代码，项目的指令 ROM 不可写。
- `ma_data` 假设非对齐访问可执行或经异常处理后恢复。当前 CPU 按约定停机，另由 `tb_top` 检查停机原因和副作用。
- 随机指令覆盖 ADDI、ADD、SUB、XOR、OR、AND，集中使用 x0–x7 制造寄存器依赖。这是局部参考模型比对，未覆盖全 ISA，也不等于官方合规认证。

## 4. 判读结果和排查失败

[整核程序测试台](../tests/isa/isa_soc.v) 从 WB 采集退休及寄存器写回，观察 Store 总线检查签名。上游成功时 a0 写 1，失败时写入 2 × TESTNUM + 3。两者都以 EBREAK 结束。非 EBREAK 停机、签名不符、缺失预期写回或 Store 地址不一致均判失败。每例上限 100000 个内核周期，另有编译和仿真进程超时。失败或超时会使脚本非零退出。

先看 `build/isa/results.json`，再查 `build/isa/<用例名>/run.log`。例如 `rv32ui-lw` 失败时运行 `python3 scripts/run_isa.py --suite rv32ui --wave`，打开对应目录的 `trace.vcd`，按最后的 PC 检查前递、访存和写回。重新运行会更新汇总和对应目录的结果。GitHub Actions 保存汇总和日志 7 天。

自动回归还单独检查默认 demo 镜像与仓库版本一致、错误返回值能触发失败、代码超 8 KiB 或数据挤占保留栈时链接失败。这些反例单独执行，不计入上表。
