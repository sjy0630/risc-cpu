# 裸机程序和指令回归

> 第 1–4 节用于固定程序和指令回归。Boot、TinyOS 和经串口下载的独立 Rider 见[第 5 节](#system-build)。

以下命令从仓库根目录执行。程序回归使用 [真实 SoC](../rtl/soc/soc_top.v) 的同步 ROM、单端口 RAM 和 MMIO，每个用例单独启动仿真。现有 18 个测试台仍用 [run_sim.py](../scripts/run_sim.py) 运行。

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

默认使用 Icarus Verilog。最后一条只需要 Python、Verilator 5、make 和 C++ 编译器。Windows 下没有 Icarus/Verilator 时也可用 Vivado XSim：`python3 scripts/run_isa.py --sim xsim --suite all --bpu 2`（`expected`/`smoke`/`check_io`/`trace_wb`/`wave` 会自动改用同名 flag 文件）。首次使用上游套件会在 build/isa 下拉取 [riscv-tests 61d7d48](https://github.com/riscv-software-src/riscv-tests/tree/61d7d4863db26c864aeeb84c8381b614b762085e/isa)。离线可用 `--upstream /path/to/riscv-tests` 指向已有仓库根目录，指定副本的版本由使用者负责。上游源码和 scalar 宏保持原样，[适配头](../tests/isa/riscv_test.h) 提供复位入口和停机约定。默认使用静态预测，上述 XSim 命令通过 `--bpu 2` 启用 2 位动态预测。回归开启前递、关闭 CSR，仅 `rv32um` 打开 M。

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

### 3.1 BPU 配置与性能基准

`run_isa.py` 可用 `--bpu {0,1,2}` 选择静态、1-bit 或 2-bit 预测（通过 `ISA_BPU` 传入
`isa_soc`），例如 `python3 scripts/run_isa.py --suite local --bpu 2`。整核性能对比、
统计口径和四个本地基准见 [Performance.md](Performance.md)；对应脚本是
[run_perf.py](../scripts/run_perf.py)。

## 4. 判读结果和排查失败

[整核程序测试台](../tests/isa/isa_soc.v) 从 WB 采集退休及寄存器写回，观察 Store 总线检查签名。上游成功时 a0 写 1，失败时写入 2 × TESTNUM + 3。两者都以 EBREAK 结束。非 EBREAK 停机、签名不符、缺失预期写回或 Store 地址不一致均判失败。每例上限 100000 个内核周期，另有编译和仿真进程超时。失败或超时会使脚本非零退出。

先看 `build/isa/results.json`，再查 `build/isa/<用例名>/run.log`。例如 `rv32ui-lw` 失败时运行 `python3 scripts/run_isa.py --suite rv32ui --wave`，打开对应目录的 `trace.vcd`，按最后的 PC 检查前递、访存和写回。重新运行会更新汇总和对应目录的结果。GitHub Actions 保存汇总和日志 7 天。

自动回归还单独检查默认 demo 镜像与仓库版本一致、错误返回值能触发失败、代码超 8 KiB 或数据挤占保留栈时链接失败。这些反例单独执行，不计入上表。

<a id="system-build"></a>

## 5. Boot 与系统程序的构建约定

[当前系统构建](../scripts/build_system.py)和[独立 Rider](../scripts/build_rider.py)共用 `-march=rv32im_zicsr -mabi=ilp32`。在线应用使用 RV32IM。三个入口都可生成 32 位整数乘除指令，均禁用压缩指令。固定镜像的 `build_program.py` 默认仍为 RV32I。

从 **未启用 RV32M 的旧版** 升级时要先构建 Boot 和 TinyOS，使用 `build_uart.tcl` 重建位流，再通过 JTAG 配置 FPGA。旧的 `ENABLE_M=0` 位流执行到 M 扩展指令时会停机，串口重传无法改变硬件参数。首次部署和应用替换见[在线加载流程](LiveC.md#deploy)。

| 触发时机 | 对象与生成方法 | 串口协议 |
| --- | --- | --- |
| 首次启动或复位后 | `python3 scripts/build_system.py` 生成 Boot 和 TinyOS Live。当前系统指令 RAM 4096 字，数据 RAM 4096 字。 | Boot 收 RV02，16 KiB 指令加 8 KiB 数据，含首尾字段共 24,592 B。 |
| 按名运行程序 | 增强终端查找 `software/programs/NAME.c` 或 `TINYOS_PROGRAMS`，自动选择分区和缓存。可手动运行 `python3 scripts/build_app.py software/programs/prime.c --slot 2`。 | AP03，分区 0/1/2 分别链接到 PC `0x4000`、`0x4800`、`0x4C00`，详见[内存图](LiveC.md#protocol)。 |
| 在 TinyOS 内换应用 | `python3 scripts/build_app.py software/programs/sum.c --out build/sum.app`。采用 `-march=rv32im -mabi=ilp32`，`ENTRY(main)`，入口 PC `0x4000`。 | 默认生成 AP02，含名称、设备声明、指令和初始数据。手动 `load --full build/sum.app` 后用 `run app` 执行。`--ap01` 为未声明设备的程序生成旧格式。 |
| 切换为独立裸机镜像 | `python3 scripts/build_rider.py`。在 Shell 执行 `reboot` 后下载。 | Boot 收 RV01，共 16,400 B，原任务结束。 |

### TinyOS Live v1.5 的独立应用

在增强终端输入 `ls` 查看程序名，`ls -l` 查看来源、状态和 PID。[程序目录](../software/programs)中的 13 个 C 示例都可以按文件名去掉 `.c` 直接运行，无需重建固件。每份源文件提供 `int main(int argc, char **argv)` 或 `int main(void)`。使用 [tinyos.h](../software/include/tinyos.h) 的输出函数，系统会通过 Shell 统一写串口。程序退出码与输出内容分开。长循环需主动让出。按名启动的程序修改后可直接再次输入程序名，手动保留的程序须先 `unload NAME`。终端按预处理后的源代码、工具链、构建脚本、链接脚本和分区检查缓存。

以下计算程序均可只输入名称，按提示录入参数。表中给出可直接执行的单行命令。交互输入方法见[用户手册第 3 章](UserManual.md#guide-03)。

| 示例 | 结果 | 参数与调度 |
| --- | --- | --- |
| `hello` | `Hello, TinyOS!` | 无参数的串口输出示例 |
| `demo 10` | `55` | 从 1 累加到 n，长循环中主动让出 CPU |
| `sum 10` | `55` | 求 1 到 n 的和，0 ≤ n ≤ 10000 |
| `state` | 每次都返回 42 | 验证全局变量的初值和清零 |
| `arithmetic 17 4` | 依次显示 68、4、1、73 | 乘积、商、余数及三者之和。a 取 0 至 65535，b 取 1 至 32767 |
| `switches` | 返回 16 位开关值 | 等待 50 ms 后读取 |
| `triangular` | 开关值为 10 时返回 55 | 取低 8 位为 n，求 1 到 n 的和 |
| `wait` | 在后台持续让出 CPU | 用 `ps` 查看 `YIELDS`，用 `kill wait` 停止 |
| `dice` | 在后台等待按键，按方向键显示 1 到 6 的点数 | 需要空闲的 LED 和数码管，用 `kill dice` 停止 |
| `fib 30` | `832040` | 0 至 47，按无符号整数显示 |
| `sort 9 3 7 1` | `1 3 7 9` | 1 至 11 个带符号 32 位整数，独立于外设任务 `swsort` |
| `prime 1000` | `168` | 0 至 1000000，省略时由终端提示输入，每 16 次试除主动让出 |
| `time matmul 1234 5678` | 两行 `19 22` 和 `43 50` | 也可用 `matmul M K N A B`。每个维度 1 至 32，元素可用连续数字或逗号分隔的带符号整数 |

`prime 1000000 &` 启动后，前台还可执行 `time matmul 1234 5678`。两者各占一个任务槽。矩阵程序预先解析逗号列表，`Compute` 逐行累加计算周期，含读取计数器的部分 ECALL 开销，排除参数解析、结果输出和行间让出。`Time` 包括板上的任务创建、调度与输出，不含编译和传输。不同版本的 `Compute` 测量边界有差异。

### 课程版构建记录（历史 RV32I 配置）

下表及其后面的 8 KiB 指令上限、`83F713EB` 镜像和构建参数对应[课程版源码](https://github.com/sjy0630/risc-cpu/tree/722fc718b5426a69dfaee06edc43c91980b0ab5f)。

Boot 驻留在位流中。主机每次下载一份完整镜像。TinyOS 将内核、Shell 和五个后台入口静态链接在一起，`run rider` 直接启动[内置任务](../software/apps/rider.c)。另行下载[裸机 Rider](../tests/c/rider.c)会覆盖 TinyOS。两种用法见[系统命令](System.md)和[切换流程](BoardResults.md#rider-demo)。

| 构建目标 | 输入与链接规则 | 输出文件 |
|---|---|---|
| Boot | `software/boot/boot_start.S`、`bootloader.c`、所需驱动，使用同目录 `boot.ld`。入口 `0x10000`，指令不超过 4 KiB，常量在低 DMEM 前 4 KiB，拒绝非空的已初始化可写段。`.bss` 和向下增长的栈共用 `0x1000–0x1FFF`，栈顶 `0x2000` | `build/boot/boot.elf`、`boot_rom.hex`（1024 字）、`boot_dmem.hex`（4096 字，未用区域补零） |
| 系统 | `software/kernel/start.S`、`trap.S`、内核、驱动、库及应用，使用 `software/link.ld`。入口为 0，指令不超过 8 KiB，静态数据自 `0x2000` 起，结束地址不大于 `0x2C00`（不含该地址） | `build/system/tinyos.elf`、`imem.hex`（2048 字）、`dmem.hex`（4096 字）。两份 hex 用于预置仿真，下载器读取 ELF |
| 裸机 Rider | `tests/c/rider.c`、`tests/asm/start.S` 和 `tests/ld/link.ld`，从 0 进入常驻程序。使用 Zicsr 读 `mcycle`，由[专用脚本](../scripts/build_rider.py)构建 | `build/rider/rider.elf`，不改动系统镜像 |

1. 三个目标共用 `-march=rv32i_zicsr -mabi=ilp32 -Os -flto -ffreestanding -msmall-data-limit=0 -nostdlib -nostartfiles` 等选项。仅 TinyOS 及内核测试使用 `-mrelax -Wl,--relax`，把可缩短的 AUIPC/JALR 调用替换为 JAL。Boot 与裸机 Rider 继续使用 `-mno-relax -Wl,--no-relax`。Boot 与系统分别输出链接映射与反汇编。
2. 各链接脚本用 `ENTRY(_start)` 指定入口，按 4 字节对齐指令和清零区。只读数据放在各自的 DMEM。栈不生成可分配 ELF 段。检查所有可分配段，拒绝地址重叠、越界和意外的孤立段。
3. 检查未定义符号、反汇编和 `.su` 栈使用报告。该版本禁止生成依赖 M 扩展或压缩扩展的指令。检查变量乘除、结构体复制和格式化是否引入未链接的运行库函数。沿最深调用路径累加栈占用，并核对[陷阱帧与哨兵预算](Kernel.md)。
4. Boot 专用导出器把取指地址减 `0x10000` 后写 ROM 文件，常量按字节地址写入 DMEM。系统目标沿用裸机 ELF32 小端和双镜像约定，独立检查段名、属性、尺寸及指令编码，另加 `0x2C00` 的严格数据上界。只下载 `rom + ram[0x2000:0x4000]`，保留 Boot 的常量和栈。载荷格式和测试向量见[下载协议](UartBoot.md)。

[构建](../scripts/build_system.py)与[下载](../scripts/download.py)入口如下。目标环境沿用第 1 节交叉工具链。下载端另需 Python 和 pySerial，串口名按实机替换。首次使用时先构建两套产物，按[系统工程配置](Workflow.md#system-project)生成并烧录位流，再运行下载命令。

```sh
python3 scripts/build_system.py
# 板端运行 Boot，显示 READY 后再下载
python3 scripts/download.py --port COM5 build/system/tinyos.elf
```

只改内核或内置应用时运行 `python3 scripts/build_system.py --system-only`，在 TinyOS 执行 `reboot`，看到 READY 后按 Ctrl+] 退出终端，重新下载系统镜像即可。只改独立 Rider 时运行 `python3 scripts/build_rider.py`，下载时选 `build/rider/rider.elf`。两者均可复用当前 UART 位流。

本次 TinyOS（帧 CRC32 为 `83F713EB`）的 `tinyos.map` 显示 `.text` 占 7684 / 8192 B，余 508 B。`.rodata`、`.data` 和 `.bss` 分别为 1012、4、496 B，`__bss_end=0x25E8`，距任务栈区域尚有 1560 B。归档或比较性能时同时记录编译选项与镜像标识。
