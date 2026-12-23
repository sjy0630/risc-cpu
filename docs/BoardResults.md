# Basys3 串口系统实测与复现

2026-12-23，代码版本 [6a0a307](https://github.com/sjy0630/risc-cpu/commit/6a0a3079e274bb7b148391f6836aabb0e86695b3)。同一块 XC7A35T 上经 JTAG 临时配置 FPGA，串口下载 TinyOS，启动 Shell、blink、sort，再回收任务、测量性能和软重启。Flash 未写入。

[板端会话记录](evidence/uart-session.txt)保留发送命令的回显、回复和主机相对时间，退格和行尾空格用可见标记表示。[仿真结果摘录](evidence/system-tests.txt)含模块、内核及引脚级测试。另见[设计总览](System.md)、[完整验收步骤](SystemValidation.md)。

## 1. 在板上运行

先在仓库根目录构建。交叉编译器采用 Ubuntu 24.04 的 RISC-V GCC 13.2.0，仿真工具为 Icarus 12.0 和 Verilator 5.020。控制板卡的电脑需装 pySerial 3.5。Windows 可在 WSL 编译，再从同一目录用 Windows 运行 Vivado 和串口工具。

```sh
sudo apt-get install gcc-riscv64-unknown-elf iverilog verilator build-essential python3-serial
python3 scripts/build_system.py
```

在配置好 Vivado 的终端执行下列命令。建工程脚本不会覆盖已有工程，已有 `build/vivado` 时先按[工程指南](Workflow.md)保存旧结果并移走旧工程。第二条命令只对唯一匹配的 Digilent XC7A35T 目标配置易失性位流。连接多块板时用 `-tclargs` 传入完整 JTAG 序列号。

```sh
vivado -mode batch -source fpga/scripts/build_uart.tcl
vivado -mode batch -source fpga/scripts/program_uart.tcl
```

USB 串口为 115200 8N1，无流控。先关闭其他占用端口的软件。本机实测端口为 COM12，换机后按实际情况替换。可以用 `python -m serial.tools.list_ports -v` 核对端口。Windows 缺依赖时先运行 `python -m pip install pyserial`。

| 当前状态 | 操作 |
|---|---|
| 板上反复发送 READY | `python scripts/download.py --port COM12 build/system/tinyos.elf`，或 `uart.cmd COM12 download` |
| 已运行 Shell | `python scripts/download.py --port COM12 --attach`，或双击 [uart.cmd](../uart.cmd) 自动选择唯一 FT2232H 端口。按回车显示提示符 |
| 需重新下载 | 输入 `reboot`，等 READY 后用 Ctrl+] 退出终端。按 BTNC 也可回到 Boot |
| 只想退出终端 | Ctrl+]。任务继续运行，重新接入无需下载 |
| 仅更改应用或内核 | `python3 scripts/build_system.py --system-only`，再复位下载 |
| 修改 Boot、RTL 或约束，或 FPGA 断电 | 修改固化内容后重建位流。仅断电时复用现有位流重新配置，再下载软件 |

`help` 列出命令。`info` 显示配置和 GPIO 寄存器快照。先看 `ps`，若只有 PID 0，则依次执行 `run blink`、`run sort`。此时 LED 闪烁，数码管显示拨码开关值。上键切换排序，左键升序，右键降序。需要运行基准时先用 `kill 1`、`kill 2` 回收后台任务，具体 PID 以 `ps` 为准。

## 2. 回归与板级证据

下列命令相互独立。引脚级测试读取第一节生成的生产镜像。板级自动验收要求板子处于 READY 状态，测试会主动发送损坏的帧并重启系统。加 `--demo` 后留在三任务演示，省略则回到 Boot。

```sh
python3 tests/system/test_download.py -v
python3 scripts/run_isa.py
python3 scripts/test_kernel.py
python3 scripts/test_system.py --wave --bad-crc
python scripts/check_board.py --port COM12 --demo
```

| 测试 | 本次结果 | 可复核的观察 |
|---|---|---|
| 主机端 | WSL 11/11 | ELF 边界、帧校验、重试、ACK 后终端接管。Windows 额外复跑时跳过 1 个 POSIX 伪终端用例 |
| 旧有功能及 UART | Icarus 17/17，指令与程序回归 60 通过、2 跳过 | UART 另经 XSim 验证。`fence_i` 与 `ma_data` 的跳过原因见[程序指南](Programs.md) |
| 内核专测 | 4/4 | 常规用例 99695 拍、87 次 ECALL、81 次恢复对照、22 次任务交接。另检测损坏的 PID 0 栈哨兵、故意翻转的 x8，以及 TX 满、RX 等待、帧错、清错与软复位。测试镜像预置，不经过下载 |
| 引脚级全系统 | 234514998 拍通过 | 434 拍/位。坏 CRC 后完整重传，核对每个指令字和数据字，看到 ACK 后从 0 取指。按键输入验证 `A372 → 237A → A732`。重启后再下载 LED 微程序，观察 `A55A`，模拟 BTNC 返回 READY |
| 实板握手 | 4 个负例均 NAK，随后两次正确下载均首次 ACK | 坏魔数、错长度、半包超时和翻转偏移 8204 的一个比特。软重启后只剩 Shell。系统指令与应用数据共 16384 B，完整帧 16400 B |
| 实板交互 | Shell、blink、sort 同时运行 | 两次 `ps` 间 blink 的 RUNS 从 1 到 3，sort 从 3 到 146。`info` 回读 LED 出现 FFFF 与 0000，SEG 与当前开关值 0001 一致。测到 EBUSY、EPERM、ESRCH、EINVAL，释放后复用 PID 1 |

`build/uart-check/boot-trap.vcd` 只采集交接、最初两次 ECALL 和一轮任务交接等窗口，窗口间有时间跳跃。波形时间单位 1 ps，周期 20 ns。`build/kernel-check/system/` 留有四个专项日志。常规测试在 `build/module-regression` 下逐个以 `iverilog -g2005 -DBATCH_SIM -I../../rtl/include -s <顶层> -o <顶层>.vvp ../../rtl/*/*.v <测试文件>` 编译并用 `vvp` 运行。Vivado 用户可用 `python scripts/run_sim.py`。

**实板观察范围**　串口回读的是 LED 和 SEG 输出寄存器。按键排序的方向、两键优先级和 BTNC 的复位路径在仿真验证。物理按键手感、灯光、数码管段序、板照及现场展示仍需现场目视确认。四个槽的占满与回收由测试专用任务覆盖。

## 3. 性能数据

串口日志中每项测 5 轮，N 为 64。各轮计数一致，表内周期/次保留小数，Shell 打印整数商。C 为原始周期数，I 为退休数，C₀ 为空循环周期。主指标 C/K 包含循环和测量成本。时间用 C/K 除以 50 MHz 换算。每条命令的含义及校验见[测量方案](SystemValidation.md)。

| 命令 | K | C | I | C₀ | 周期/次 | µs/次 |
|---|---:|---:|---:|---:|---:|---:|
| `bench sort` | 64 | 9130 | 6548 | 290 | 142.66 | 2.853 |
| `bench syscall` | 64 | 30506 | 20948 | 290 | 476.66 | 9.533 |
| `bench switch` | 128 | 86506 | 60436 | 290 | 675.83 | 13.517 |
| `bench memory` | 64 | 1001 | 727 | 545 | 15.64 | 0.313 |

切换按单次交接计。引脚仿真核对了 320 次计时内往返以及 4 次轮间让出往返。访存按先写再读一个 32 位字计，有效带宽约 25.57 MB/s。基准只覆盖指定循环。协作式内核不能强制中断不让出 CPU 的任务。

## 4. 容量与布线

| 项目 | 结果 |
|---|---|
| 核心 | RV32I + Zicsr，前递开启，静态预测，M 扩展关闭，M 态 |
| Boot | 指令 856/4096 B，常量 20 B，静态栈分析最大调用链 96 B |
| 系统 | 指令 6440/8192 B。只读数据 800 B，初值 4 B，BSS 480 B，另有链接对齐。四个任务栈与一个调度栈各 1024 B |
| 时序 | Vivado 2019.1，xc7a35tcpg236-1。50 MHz。WNS +1.443 ns，WHS +0.032 ns，TNS、THS 均为零，6273 个端点无建立和保持违例 |
| 资源 | LUT 2558，FF 2198，BRAM Tile 7，DSP 0。布线 DRC 违例 0 |
| 约束范围 | 无缺时钟寄存器，无未约束的内部最大延迟端点。22 个输入和 28 个输出未设外部同步延迟，包括异步人机输入、串口和显示信号。不能据此声称所有外部 I/O 均已验证时序 |

`build/reports/` 包含时钟、检查、CDC、布线时序、资源和 DRC 报告。最差路径见[时序记录](Timing.md#system-timing)。复建时两份 Boot hex 和两份系统 hex 均逐字节一致，ELF 的符号表含编译器产生的临时目标文件名。请用下载帧和固化镜像核对部署内容。

- 实测系统帧 CRC32 为 `AA62EFDC`。帧 SHA-256 为 `994a5a57d1e967eb0a6d92aeb7507b8e3108cb1bb44ba648fa873fff88d1204f`。
- 本次位流 SHA-256 为 `28d95d3e98083453ef89f8acc2e54b1b8626b0a30d3c2bc8b0ceaaa4d0d2a219`。位流重新实现后应另记版本。
- 本轮实现包含 Codex 生成的 RTL、固件、测试和文档。按课程要求在报告末尾如实披露 AI 的实际使用情况，勿直接沿用早期分工中的独立编写表述。
