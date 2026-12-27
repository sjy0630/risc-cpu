# RISC-CPU · Basys3 上的五级流水线处理器

[TinyOS 用户手册](docs/UserManual.md) · [设计文档](docs/README.md) · [验证记录](docs/evidence/README.md)

在 Basys3 上用 Verilog 实现的 32 位 RISC-V 处理器，支持 RV32IM、Zicsr 和机器模式下的陷入与返回。串口启动配置以 50 MHz 运行 TinyOS Live v1.5。电脑端把 C 程序交叉编译成机器码，经 UART 传到板上执行。更换应用无需重新综合或下载位流。

例如，在增强终端里输入 `fib 30`，电脑端会查找 [fib.c](software/programs/fib.c)，按可用分区编译或读取缓存。TinyOS 装入程序并传递参数，CPU 执行后返回 `832040`。详见[应用装载协议](docs/LiveC.md#protocol)和[实板记录](docs/BoardResults.md#live-v15)。

## 从哪里开始

| 目的 | 入口 |
| --- | --- |
| 跟踪一条指令的执行过程 | [RTL 阅读指南](rtl/README.md) · [整核连接](rtl/core/cpu_top.v) · [指令执行轨迹](tests/trace/) |
| 复现仿真与性能实验 | [测试台](tb/README.md) · [程序回归](docs/Programs.md) · [分支预测对照](docs/Performance.md) |
| 在 Basys3 上运行 TinyOS | [从源码构建与上板](docs/LiveC.md#deploy) · [串口操作](docs/Shell.md) · [常见故障](docs/UserManual.md#guide-07) |
| 编写并运行 C 应用 | [13 个示例](software/programs) · [编程接口](docs/UserManual.md#guide-05) · [分区和装载协议](docs/LiveC.md#protocol) |
| 打开或重新生成 Vivado 工程 | [工程脚本](fpga/scripts) · [生成独立工程](docs/Workflow.md#submission) |

**工作目录**　克隆仓库后，从含 `uart.cmd` 的仓库根目录执行命令。课程提交包把相同的命令行入口放在 `risc_cpu/demo/`，Vivado 则打开 `risc_cpu/risc_cpu.xpr`。源码仓库不附带已生成的工程、位流和 ELF。

## 复现一次仿真

在已配置 Vivado 2019.1 和 Python 3 的命令行中执行以下命令，无需连接开发板。

```sh
python scripts/run_sim.py tb_top tb_soc
python tests/trace/run_witness.py
```

第一条运行整核和 SoC 测试，去掉两个测试名即可运行全部 18 个测试台。第二条按程序地址核对写回、存储、陷入和停机事件，最后应显示 `TB PASS (directed ISA trace)` 和 `55 distinct mnemonics`。

在 Linux 或 WSL 中也可使用 Icarus Verilog 和裸机 RISC-V GCC。以下命令先核对 C 程序的返回值，再运行完整回归。首次运行全套用例需要 Git 获取指定版本的 [riscv-tests](https://github.com/riscv-software-src/riscv-tests)。

```sh
python3 scripts/build_program.py data
python3 scripts/run_isa.py --program-expected 42
python3 scripts/run_isa.py --suite all --bpu 2
```

## 在板上运行 C 程序

按[部署步骤](docs/LiveC.md#deploy)构建 Boot 和 TinyOS，再用 Vivado 生成并配置串口位流。打开 PowerShell，将 `COM12` 换成实际串口号。

```powershell
.\uart.cmd COM12 check
.\uart.cmd COM12 download
```

在 `tinyos >` 下依次输入以下命令。运行源码需要电脑端或 WSL 中的 RISC-V 交叉编译器。

```text
ls
fib 30
sort 12 -3 7
wait
ps
kill wait
```

`sort` 应输出 `-3 7 12`。`wait` 在后台主动让出 CPU，运行 `ps` 可观察任务状态。系统采用单核协作式调度，Shell 常驻 PID 0，另有三个任务槽。所有任务共享机器模式地址空间，请只加载可信程序。

## 设计与验证

- **流水线**　顺序单发射，支持数据前递和局部停顿。分支在 EX 级纠正预测，串口配置启用 BTB 和 2 位饱和计数器。[控制逻辑](rtl/control) · [架构设计](docs/Architecture.md)
- **乘除法**　独立乘法每拍可发射一条，紧邻使用乘积的 EX 操作需停一拍。Radix-4 除法器按被除数幅值跳过前导零字节。[乘除法器](rtl/ex_stage/mul_div.v) · [整核定向测试](tb/core/tb_mul_pipeline.v)
- **软件**　Boot 接收系统镜像。内核通过 ECALL 和 MRET 完成系统调用与任务切换，Shell 支持分区装载和卸载。[Boot](software/boot) · [内核](software/kernel) · [Shell](software/apps/shell.c)

| 项目 | 已记录的结果 | 依据 |
| --- | --- | --- |
| 硬件与指令 | 18 个测试台通过，程序回归 60 项通过、2 项跳过。补充测试覆盖 55 种指令 | [定向指令测试](tests/trace/) · [回归范围](docs/Programs.md) |
| 分支预测 | 同一镜像下，2 位预测比静态不跳转少用 12.29%–20.73% 的周期，范围限于四个基准 | [性能对照](docs/Performance.md) · [复现脚本](scripts/run_perf.py) |
| 串口版布局布线 | 50 MHz，WNS +1.559 ns，WHS +0.035 ns，仅针对已约束的内部路径 | [资源与约束范围](docs/Timing.md#uart-final) |
| TinyOS Live v1.5 | Basys3 上验证三个应用共存、忙时拒绝替换、卸载及分区复用 | [实板记录](docs/BoardResults.md#live-v15) · [串口日志](docs/evidence/tinyos-v15-load.txt) |

`FENCE.I` 与非对齐异常恢复未纳入通过范围。早期配置的实测数据在[验证记录](docs/evidence/README.md)中按版本列出。小组分工及 AI 工具使用情况见[开发记录](docs/Development.md)。

<a id="license"></a>

## 许可证

本项目的原创 RTL、软件、测试、脚本、工程配置和配套技术文档采用 [MIT 许可证](LICENSE)。

性能专项报告、个人材料及历史版本中的课程报告、源文件和附图均不在 MIT 授权范围内，相关权利由各自权利人保留。第三方材料沿用各自的许可条款。
