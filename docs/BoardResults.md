# Basys3 串口系统实测与复现

<a id="live-v15"></a>

## TinyOS Live v1.5 分区加载与回收 · 2026-12-27

[串口日志](evidence/tinyos-v15-load.txt)记录了 Basys3 上的 RV32IM + Zicsr 系统，50 MHz，UART 115200 8N1，RV02 系统帧 CRC32 为 `083EEA79`。硬件配置与时序见[布局布线结果](Timing.md#uart-final)。

| 操作 | 观察结果 |
| --- | --- |
| 依次手动载入 `fib`、`wait`、`state`，再装入 `sum` | 三个分区均被保留，第四次装载返回 `ENOSPC` |
| 运行 `wait` 并尝试卸载或整块覆盖 | 返回 `EBUSY`，运行中的镜像得到保护 |
| 停止并卸载 `wait`，再装入 `sum` | 分区 1 可复用，`fib` 和 `state` 保留并可执行 |
| 卸载整块镜像后重新装入预编译的 `fib` | `slots` 返回 `SLOTS 7`，`fib 30` 输出 `832040` |

[系统验证](SystemValidation.md)另列主机测试和 UART 引脚仿真。下文的矩阵计时来自 v1.2，引用时请保留固件版本和计时区间。

<a id="live-v12"></a>

## TinyOS Live v1.2 实板复测 · 2026-12-26

Basys3 使用 `dd357dc` 的 RTL 和 Boot，Vivado 2019.1 重新生成并通过 JTAG 配置位流，`DONE=1`，未写 Flash。50 MHz，完整前递，`ENABLE_M=1`、`BPU_MODE=2`、`ENABLE_CSR=1`。Boot 和 TinyOS 由 RISC-V GCC 13.2.0 以 `rv32im_zicsr` 编译，在线应用为 `rv32im`。固定裸机模式的参数保持不变。[时序及资源](Timing.md#timing-v12) · [综合参数、镜像哈希与反汇编](evidence/shell-v12-implementation.txt)

本轮优化后的 RV02 帧 CRC32 为 **`6A8C88EF`**。系统指令占 13,996 / 16,384 B，比优化前少 120 B。系统静态数据占 3,008 / 3,072 B，剩余 64 B。Shell 栈帧 400 B，任务栈各 1 KiB。串口为 115200 8N1。保存的串口文本去除了行末空格，255/256 字符边界的完整输入见 [check_board.py](../scripts/check_board.py)。以下结果来自自动测试与串口回读，手动拨码、按键及灯光的目视记录见下方历史章节。

| 复测项目 | 实测结果 |
| --- | --- |
| [主机测试](evidence/shell-v12-unittest.txt) | 55 项全部通过，含应用指令反汇编、AP01、终端补全与交互式矩阵输入。 |
| [引导与命令](evidence/shell-v12-board.txt) | 魔数、长度、半帧和 CRC 四种异常均收到 NAK，随后下载首次 ACK。重启后再次首次 ACK。255 字符命令成功，256 字符整行拒绝。`time fib 30` 返回 832040，5,267 周期。 |
| [任务和外设](evidence/shell-v12-board.txt) | LED 状态在 0000 与 FFFF 间交替。资源互斥、按名重启、异步通知后补全未输入完的命令均通过。 |
| [运行时加载](evidence/shell-v12-live.txt) | `sum.c` 两次返回 55，`state.c` 两次返回 42。`arithmetic.c` 的 `mul`、`div` 和 `rem` 实际执行，结果 457122。开关为 `0x000F` 时 `triangular.c` 返回 120。CRC 错误与接收超时后恢复，最大 4096 + 2048 B 的应用成功运行。 |
| [四任务](evidence/shell-v12-live.txt) | Shell、blink、sort、wait.c 占满四槽。两次 `ps` 间应用 YIELDS 从 1,887 增至 51,075，blink 和 sort 也有推进。重复装载返回 EBUSY，新开 prime 返回 ENOSPC。四任务下 `matmul` 返回正确结果，计 581 周期。 |
| [矩阵与输入](evidence/shell-v12-matrix.txt) | 两版固件的四组固定输入均得到预期结果。新版另通过 60 组随机有符号矩阵及板端 Ctrl+C/U/L 检查。 |

### 同一块板上的矩阵对照

同一份位流、同一套工具链，仅运行 Shell。先下载 `dd357dc` 原固件（`A39DB6B7`），再下载改用直接乘法、按低 32 位累加的固件（`6A8C88EF`）。两版均启用 M 扩展和动态预测。每条命令预热一次，随后取 9 次 `Cycles` 的中位数。周期减少比例按两次中位数之差除以原中位数计算。

| 命令或输入 | 输出 | 原固件 | 优化后 | 周期减少 |
| --- | --- | ---: | ---: | ---: |
| `matmul`，专用 2×2 | `19 22 / 43 50` | 783 | 523 | 33.2% |
| `matmul 2 1234 5678`，通用 2×2 | `19 22 / 43 50` | 8,722 | 8,391 | 3.8% |
| `matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12` | `22 24 / 139 154` | 12,740 | 12,223 | 4.1% |
| `matmul 1 8 1 1,2,3,4,5,6,7,8 -1,-2,-3,-4,-5,-6,-7,-8` | `-204` | 9,234 | 5,904 | 36.1% |

专用路径在输出前结束计时。通用路径还包括逐项查找、解析、结果格式化和串口输出。请按行比较两版固件，避免把这些降幅解释为分支预测收益或纯乘法器加速比。低 32 位运算由无符号乘加实现，通用版按补码显示。`-2147483648 × (-1)` 和 `2147483647 + 1` 的结果均显示为 `-2147483648`。

### 系统开销

[串口原始计数](evidence/shell-v12-board.txt)中每项 5 轮均为 OK。C、I 和 C0 为各自中位数。每次开销取 C/K，保留读数开销，板上摘要向下取整。切换按单次交接计，访存按写后读一字计。

| 命令 | K | C | I | C0 | 周期/次 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `bench sort` | 64 | 7,286 | 6,484 | 168 | 113.84 |
| `bench syscall` | 64 | 26,162 | 20,692 | 168 | 408.78 |
| `bench switch` | 128 | 73,270 | 59,220 | 168 | 572.42 |
| `bench memory` | 64 | 755 | 727 | 299 | 11.80 |

### 复现步骤

先按[部署步骤](LiveC.md#deploy)构建并配置 RV32IM 位流，停在 Boot 的 `READY`，关闭占用串口的终端。在仓库根目录执行以下命令。串口号按实际连接替换。第一项实板测试结束时回到 Boot，第二项保留 Shell、blink、sort 和可再次运行的 sum.c。

```powershell
$env:PYTHONPATH = "$PWD\build\host"
py -3 -B scripts/check_board.py --port COM12
py -3 -B scripts/check_live.py --port COM12
```

主机测试在配置好 RISC-V GCC 的 Ubuntu 或 WSL 中运行 `python3 -B -m unittest discover -s tests/system -p 'test_*.py' -v`。复现矩阵对照时另用 `dd357dc` 源码构建原固件，按表中顺序分别执行两组命令。若要复现随机数据，使用 Python `random.Random(20261226)`，每次用 `randint(1,3)` 依次选 M、K、N，再用 `choice` 从 `[-2147483648,-100000,2147483647,100000,0,-1,1,3,99,-17]` 依次选取 A 和 B 的行优先元素。按普通整数计算点积后截取低 32 位，转为有符号值逐项比较。

<a id="live-results"></a>

## TinyOS Live 在线加载实测 · 2026-12-23

[TinyOS Live 实测版本 51f2e75](https://github.com/sjy0630/risc-cpu/commit/51f2e750704f0b9d16a2904ed2aac3e1ee51d7c9) 已合入 `main`，基于[课程版 722fc71](https://github.com/sjy0630/risc-cpu/commit/722fc718b5426a69dfaee06edc43c91980b0ab5f)。首次运行请看[从拉取代码到启动 Shell](LiveC.md#deploy)。报告引用可按下表对应，详细命令和板端计数见[复现与验证](LiveC.md#results)。

| 版本 | 如何换程序 | 实板场景与依据 |
| --- | --- | --- |
| 课程版 RV01，系统 CRC `83F713EB` | `run` 选择已静态链接的任务。换成新的整机镜像需要回到 Boot。 | Shell、blink、sort、prime。`run prime 1000000` 最终返回 78498，见[课程版人工记录](evidence/four-tasks.txt)。 |
| Live 版 RV02，系统 CRC `B62E68B0` | 首次启动系统后，用 AP01 单独传入一个程序，再执行 `run app`。可重复运行，换包时无需重启 OS。 | Shell、blink、sort、app。用 `wait.c` 观察任务交替推进，终止后可重新加载，见[自动验收日志](evidence/live-board.txt)。 |
| Live v1.1 RV02，系统 CRC `2687DF4A` | 沿用 Live 位流和 AP01。支持 `appinfo` 检查镜像，按名称管理任务。 | [实板命令与外设](evidence/shell-v11-board.txt)、[实板加载](evidence/shell-v11-live.txt)、[终端操作与计时口径](Shell.md)。 |
| Live v1.2 RV02，系统 CRC `6A8C88EF` | 启用 RV32M 与 2 位预测，需使用配套位流。支持 `load 路径` 和 `mm`。 | [2026-12-26 实板复测与矩阵对照](#live-v12) |

### 可直接用于报告的实验结论

在 Basys3 的 50 MHz 单核五级流水线 CPU 上，TinyOS 通过独立的 4 KiB 指令区接收电脑交叉编译的 C 程序。校验成功后，内核按普通任务分配栈和 PID，从 `0x4000` 进入 `main`。以 `sum.c` 为例，64 B 的机器码封装成 80 B 的串口帧，连续两次运行都返回 55。加载 `wait.c` 后，PID 3 主动让出 CPU，两次 `ps` 之间其 YIELDS 由 1,321 增至 41,928，blink 和 sort 的 RUNS 分别增加 1 和 64。其间 Shell 仍能执行矩阵乘法。`kill 3` 后只剩原来的三个任务，下一次下载和运行成功。该实验验证了单核协作式调度与运行时换装程序。系统仅有一个外部应用槽，四任务包含 Shell 和两项内置后台任务。

### 报告配图与数据来源

| 主题 | 操作与观测 | 报告引用 |
| --- | --- | --- |
| 运行时加载 | 当时在空提示符使用旧路径 `load software/live/sum.c`，看到 `APP OK` 后运行。示例 `state.c` 修改全局变量，重跑仍为 42。 | [加载与数据恢复](LiveC.md#protocol)、[板端结果与主机标注](evidence/live-board.txt) |
| 资源互斥和异常恢复 | 运行中的 app 拒绝覆盖和重复启动，均为 `EBUSY`。损坏的 CRC 和接收超时各返回一次 `EIO`，之后 `fib 30` 返回 832040。 | [验收脚本](../scripts/check_live.py)、[异常路径及恢复](LiveC.md#results) |
| 调度与计算 | 实板四任务下 `matmul` 输出 `19 22 / 43 50` 和 977 周期。引脚级仿真中同一默认输入为 921 周期。两者运行条件不同，差值不能直接作为一次任务切换开销。 | [实板验收](evidence/live-board.txt)、[仿真日志](evidence/live-sim.txt) |
| 资源和时序 | 对比同一器件上两次 50 MHz 实现，列出指令容量、LUT、FF、BRAM、WNS 与 WHS。 | [实现对照和时序约束范围](Timing.md#live-timing)、[Vivado 摘录](evidence/live-implementation.txt) |

## 课程版验证记录

以下第 1 节起为课程版历史数据。重跑该版请使用上表对应的源码版本和位流。Live 的镜像、脚本和资源占用见上方独立记录。

2026-12-23 在 Basys3（XC7A35T）上完成三轮验证。第一轮用 [6a0a307](https://github.com/sjy0630/risc-cpu/commit/6a0a3079e274bb7b148391f6836aabb0e86695b3) 的硬件、Boot 和 TinyOS 做自动验收。第二轮保留同一份位流，手动验证多任务、外设互斥和性能，再经 UART 换成 Rider 裸机程序，最后重新下载 TinyOS。第三轮用[新版内置应用镜像](#os-apps)验证四槽并发、任务结束通知和 OS 内 Rider。断电重连后用 JTAG 重新配置同一份位流，再用串口下载新版 TinyOS，完成[四任务人工复测](#four-tasks)。全程未写 Flash。

[自动验收日志](evidence/uart-session.txt)保留主机相对时间。[人工操作与串口回显摘录](evidence/rider-session.txt)区分目视观察、主机提示和板端回复。[仿真结果摘录](evidence/system-tests.txt)含模块、内核及引脚级测试。另见[设计总览](System.md)、[完整验收步骤](SystemValidation.md)。

## 1. 在板上运行

### 1.1 首次构建和连接

取包含 [Rider 源码](../tests/c/rider.c)和[构建脚本](../scripts/build_rider.py)的版本，见 [PR #6](https://github.com/sjy0630/risc-cpu/pull/6)。仓库不含生成的 ELF、位流或 Python 依赖。下列命令均从仓库根目录执行。实测为 Ubuntu 24.04、RISC-V GCC 13.2.0、Icarus 12.0、Verilator 5.020、Vivado 2019.1。Windows 用户可在 WSL 中打开同一个 Windows 工作目录编译，再用 Windows 访问 JTAG 和 COM 口。

```sh
sudo apt-get update
sudo apt-get install python3 gcc-riscv64-unknown-elf
python3 scripts/build_system.py
python3 scripts/build_rider.py
```

第一条构建命令生成 Boot 固化镜像和 `build/system/tinyos.elf`。第二条编译独立的 `build/rider/rider.elf`，保留系统镜像。只改 Rider 时只需重跑第二条。当前 Rider 共用 RV32IM + Zicsr 参数，课程版使用 RV32I + Zicsr。Rider 使用 `mcycle`，要使用这里的专用脚本。

在配置好 Vivado 的终端执行下列命令。建工程脚本不会覆盖已有工程，已有 `build/vivado` 时先按[工程指南](Workflow.md)保存旧结果并移走旧工程。第二条命令只对唯一匹配的 Digilent XC7A35T 目标配置易失性位流。连接多块板时用 `-tclargs` 传入完整 JTAG 序列号。

```sh
vivado -mode batch -source fpga/scripts/build_uart.tcl
vivado -mode batch -source fpga/scripts/program_uart.tcl
```

USB 串口为 115200、8N1、无流控。关闭其他占用串口的程序。从设备管理器确认端口，以下示例用本机的 COM12。Windows PowerShell 先检查 Python 3.9+ 和 pySerial。若已有依赖，跳过安装。

```powershell
.\uart.cmd COM12 check
# 仅在缺少 pySerial 时，使用以下一条安装命令
py -3 -m pip install --target .\build\host pyserial==3.5
# 若使用已激活的 Conda 且没有 py 启动器，可改用
# & "$env:CONDA_PREFIX\python.exe" -m pip install --target .\build\host pyserial==3.5
.\uart.cmd COM12 check
```

出现 `Python was not found` 并提示 Microsoft Store 时，旧脚本可能命中了 WindowsApps 的占位入口。新版 [uart.cmd](../uart.cmd) 优先检测 Conda，再找 `py -3` 和 PATH 中的解释器，跳过 WindowsApps，并实际导入 pySerial。`check` 打印解释器与模块路径，不打开串口，也不检测板卡。WSL 内安装的 Python 包不会自动出现在 Windows 解释器中。

| 当前状态 | 操作 |
|---|---|
| 板上反复发送 READY | PowerShell 执行 `.\uart.cmd COM12 download` 下载 TinyOS，或 `.\uart.cmd COM12 rider` 下载 Rider。成功后自动进入终端 |
| 板上已有程序 | `.\uart.cmd COM12` 只接入。TinyOS 按回车，Rider 按 `?`。也可双击脚本自动选择唯一 FT2232H 端口 |
| 需重新下载 | TinyOS 输入 `reboot` 并回车，Rider 只按 `q`。等 READY 后用 Ctrl+] 退出终端。程序无响应时可按中央 BTNC 强制复位 |
| 只想退出终端 | 在 TinyOS 提示符输入 `exit`（Boot/Rider 状态按 Ctrl+]）。任务继续运行，重新接入无需下载 |
| 仅更改 TinyOS 任务或内核 | `python3 scripts/build_system.py --system-only`，再复位下载 |
| 仅更改 Rider | `python3 scripts/build_rider.py`，再复位下载 |
| 修改 Boot、RTL 或约束，或 FPGA 断电 | 修改固化内容后重建位流。仅断电时复用现有位流重新配置，再下载软件 |

Linux 主机可安装 `python3-serial`，用 `python3 scripts/download.py --port /dev/ttyUSB1 build/system/tinyos.elf`。替换末尾参数为 `build/rider/rider.elf` 或 `--attach` 即可下载 Rider 或只连接。按实际串口设备名替换示例。若报端口忙，先关闭另一个终端。若卡在 `Waiting for READY`，确认板上是否仍在跑应用、串口号是否正确以及是否已配置 UART 位流。

<a id="manual-demo"></a>

### 1.2 复现多任务、设备互斥和计算回传

在 `tinyos >` 后逐条输入，每条按回车，等提示符返回再继续。`ps` 显示 PID、状态、调度次数和主动让出次数。以下以 blink 为 PID 1、sort 为 PID 2 举例，始终按当时的 `ps` 替换编号。

| 操作 | 观察与判据 |
|---|---|
| `ps`，仅有 Shell 时执行 `run blink`、`run sort`，再 `ps` | 见 shell、blink、sort 三行。两个后台任务在两次更新之间常显示 SLEEP，稍后再查 RUNS 应增加 |
| 只拨上 SW15 和 SW0，用 `sw` 检查输入。按左键，若仍显示 8001，按一次上键开启排序。再按右键、左键 | 现场目视为 `0018 → 8100 → 0018`，LED 持续闪烁。程序按四个十六进制位排序，保留前导零 |
| 每次切换方向后等显示稳定，输入 `info` | 可追加核对串口返回的 `SW=0x8001` 与 `SEG=0x0018` 或 `SEG=0x8100`。这是复现时的预期读数，本轮该组输入记录的是目视结果 |
| `led 0xAAAA`，`kill 1`，再依次输入 `led 0xAAAA` 和 `led 0x5555` | 首次返回 EBUSY。停止 blink 后可切换两组交错灯，按右键仍能降序排序。执行 `run blink` 后恢复闪烁 |
| 用 `ps` 查编号，逐个 `kill` 后台任务，保留 PID 0。执行 `bench switch`，结束后再 `ps` | 五轮均应 OK，退出后只剩 Shell。前两轮实验显示 675，新版为 667。详见[性能口径](#3-性能数据) |

<a id="rider-demo"></a>

### 1.3 同一份位流往返切换 TinyOS 与 Rider

1. 在 TinyOS 输入 `reboot` 并回车。看到 `READY` 后按 `Ctrl+]` 释放串口，回到 PowerShell。
2. 执行 `.\uart.cmd COM12 rider`。主机收到 ACK 后接入终端，板端输出 `RIDER / bare metal / 50 MHz`。数码管显示 `CAFE`，灯点在 LED0 至 LED15 之间往返。
3. 先把开关全部拨下。SW0 拨上可将步进间隔从 200 ms 改为 60 ms，SW1 加入镜像，SW2 将当前点与前两步合并为拖尾。上键 BTNU 切换暂停与运行。暂停只冻结位置，拨码与串口仍有效。中央 BTNC 会复位。
4. 关闭镜像和拖尾，按上键暂停，数码管显示灯位图。按 `?` 查看 `SW`、`LED` 和 `SEG`，再拨上 SW1 并按 `?`。这次停在 LED12，灯型从 `1000` 变成 `1008`。若停在 LED i，新增镜像为 LED (15−i)，应按实际停点判断。
5. 只按小写 `q`，无需回车。看到 `RIDER -> BOOT` 和 `READY` 后按 `Ctrl+]`，回到 PowerShell 执行 `.\uart.cmd COM12 download`。看到 TinyOS 横幅和 `tinyos >` 后执行 `info`、`ps`，确认只有 PID 0。
6. 执行 `run blink`、`run sort`，间隔几秒重复 `ps`、`info`。本次 blink 的 RUNS 从 1 增至 12，sort 从 1 增至 594，LED 回读先后为 FFFF、0000，SEG 为 0002。计数和灯相位随取样时刻变化。按 `Ctrl+]` 可让板子保持三任务演示。

| 第二轮实验装载的镜像 | 指令段大小 | 帧长 | 帧尾 CRC32 | 主机应答记录 |
|---|---:|---:|---|---|
| Rider | 820 B | 16400 B | `E2827AE4` | ACK after 1 attempt(s) |
| 恢复 TinyOS | 6440 B | 16400 B | `AA62EFDC` | ACK after 1 attempt(s) |

指令段大小取 ELF 的 `.text`。下载帧按固定容量填充，包含 12 B 帧头、8 KiB 指令、8 KiB 数据与 4 B 校验。两次均从 Boot ROM 跳至地址 0，使用相同硬件，原任务上下文不保留。详见[下载与终端分工](UartBoot.md#uart-roles)。

<a id="os-apps"></a>

### 1.4 新版 TinyOS 内置应用和异步结果

已有 UART 位流时在仓库根目录运行 `python3 scripts/build_system.py --system-only`。从旧系统 `reboot`，见 READY 后按 `Ctrl+]`，在 PowerShell 执行 `.\uart.cmd COM12 download`。这一次更新换掉整个系统。此后所有命令均在 `tinyos >` 内运行，期间不用再次下载或复位。

| 逐条输入 | 结果与操作 |
|---|---|
| `run rider`、`ps`、`info` | 从空载启动时分配 PID 1。LED 跑灯，SEG 为 CAFE。SW0 加速、SW1 镜像、SW2 拖尾，按上键暂停时 SEG 和 LED 都显示灯型。用 `info` 回读，在 OS 中不用裸机的 `?` 和 `q` |
| `fib 30`、`prime 1000`、`sort 9 3 7 1` | 依次得到 832040、168、`1 3 7 9`。分别计算 F(n)、不超过 n 的素数个数、四个十进制数字的升序排列。前台上限分别为 47、10000 和每项 9 |
| `matmul`、`matmul 1001 9876` | 默认输入 `1234 5678`，每串按行填充 2×2 矩阵。第一组输出两行 `19 22`、`43 50`，第二组用单位矩阵得到 `9 8`、`7 6`。本轮实测 921 和 945 拍，含两次读周期调用之间的系统开销，排除结果打印 |
| `run prime 100000`、`ps` | 命令立即返回 PID，可继续输入其他命令。只输入 `fi`，不回车，等后台完成，预期出现 `[PID 2] prime 100000 exit 9592`，并重绘原输入。再补 `b 30` 回车应得 832040。无参数时上限默认 100000，可指定 0…1000000 |
| `run blink`、`kill 1`、`run blink`、`run sort` | Rider 独占 LED 和 SEG，第一次启动 blink 应返回 EBUSY。停止 Rider 后可同时运行 blink 和 sort。PID 按实机替换 |
| `run prime 1000000`、`ps` | 演示四槽同时在用。观察自然退出时等待 78498。若要验证取消，在另一次运行中用 `kill 3` 提前停止，不应再报告该次结果。跑基准前需清空后台任务 |

第三轮[板端日志](evidence/apps-session.txt)中，自动验收用 30000 做异步输入测试，实际收到 `[PID 2] prime 30000 exit 3245`。预先输入的 `fi` 在通知后保留，补入 `b 30` 得 832040。四槽测试对 1000000 的任务只验证启动、调度和取消。日志时间为主机接收记录时刻，退格显示为 `<BS>`，连续的行尾空格用 `<SPx数量>` 表示，不用于测量 CPU 周期。

新版帧长 16400 B，CRC32 为 `83F713EB`，SHA-256 为 `dffbd8e1f5dab9b905ff8ce6ca7c7e47a2b7dfee2ca9814360b14b8cdc8d5013`。两次自动下载均首次 ACK。[发送和接收机制](UartBoot.md#uart-roles)说明为什么运行期可以传入参数，但新机器码需经 Boot 重新装载。

<a id="four-tasks"></a>

### 1.5 四任务并发与自然退出

[人工实测摘录](evidence/four-tasks.txt)包含两次任务表、矩阵乘法输出和操作者确认。复测期间没有更换系统镜像。

1. 用 `run rider` 启动内置应用。暂停后 `info` 显示 LED 与 SEG 一致。后台执行 `run prime 100000` 时，输入 `fi` 暂不回车。收到 9592 后输入行仍保留 `fi`，补上 `b 30` 后得到 832040。
2. 查 `ps` 并停止 Rider，本次为 `kill 1`。依次执行 `run blink`、`run sort`、`run prime 1000000`。PID 1 复用于 blink，sort 和 prime 分别分配到 2 和 3。注意百万上限仅适用于后台命令，前台 `prime 1000000` 和后台 `run prime 10000000` 都会返回 EINVAL。
3. 在计算完成前执行两次 `ps` 和一次 `matmul`。等待素数统计自然结束，本次收到 **78498**。再次 `ps` 时只剩三个任务。操作者确认了最终行数，未记录最后一次的逐项计数。

| PID 与任务 | 两次状态 | RUNS 第一次 → 第二次 | RUNS 增量 | YIELDS 第一次 → 第二次 | YIELDS 增量 |
|---|---|---:|---:|---:|---:|
| 0 shell | RUNNING | 6512 → 6626 | 114 | 489 → 498 | 9 |
| 1 blink | SLEEP | 338 → 339 | 1 | 0 → 0 | 0 |
| 2 sort | SLEEP | 15520 → 15580 | 60 | 0 → 0 | 0 |
| 3 prime | READY | 523640 → 532305 | 8665 | 523640 → 532305 | 8665 |

两次取样间，四个任务的 RUNS 均增加，说明各自都获得了执行机会。采样时 Shell 执行查询，blink、sort 在两次更新之间睡眠，prime 已就绪。内核每次重新选中任务时增加 RUNS，包括让出后再次选中原任务的情况。因此 prime 的 8665 次主动让出不能直接当作 8665 次跨任务切换。两次输出没有时间戳，且 `ps` 逐行取样，不能据此推算精确耗时或 CPU 占用率。

手工输入 `matmull` 返回 EINVAL，改为 `matmul` 后输出 `19 22` 和 `43 50`。四槽会话记录为 977 拍（19.54 µs），自动验收中同一组输入为 921 拍（18.42 µs）。两次结果矩阵相同。计时包含两次 CYCLE 读数之间的系统调用开销，没有足够证据把 56 拍差异归因于任务切换。

## 2. 回归与板级证据

下列命令相互独立。引脚级测试读取第一节生成的生产镜像。板级自动验收要求板子处于 READY 状态，测试会主动发送损坏的帧并重启系统。加 `--demo` 后留在三任务演示，省略则回到 Boot。

```sh
sudo apt-get install iverilog verilator build-essential python3-serial
python3 tests/system/test_download.py -v
python3 scripts/run_isa.py
python3 scripts/test_kernel.py
python3 scripts/test_system.py --wave --bad-crc
```

以下两种方式按串口所在主机任选一种。Linux 上用 `python3 scripts/check_board.py --port /dev/ttyUSB1 --demo`。Windows 若按第一节装到了项目目录，可用以下 PowerShell 命令。若使用 Conda，把最后的 `py -3` 替换为 `& "$env:CONDA_PREFIX\python.exe"`。

```powershell
$savedPath = $env:PYTHONPATH
try {
    $env:PYTHONPATH = "$PWD\build\host;$savedPath"
    py -3 scripts/check_board.py --port COM12 --demo
} finally {
    $env:PYTHONPATH = $savedPath
}
```

新版复核时，WSL 主机测试 11/11，四项内核仿真通过。常规用例 107646 拍，101 次 ECALL、93 次恢复对照、25 次任务交接。运行 `python3 scripts/test_system.py --bad-crc` 验证真实波特率下的[新版引脚仿真](evidence/apps-sim.txt)，共 255102898 拍，3629 次陷入和返回。覆盖损坏帧恢复、计算、Rider 暂停与恢复、异步通知、旧版排序和两次软硬复位。下面保留初版测试记录以便复核。

| 测试 | 初版结果 | 可复核的观察 |
|---|---|---|
| 主机端 | WSL 11/11 | ELF 边界、帧校验、重试、ACK 后终端接管。Windows 额外复跑时跳过 1 个 POSIX 伪终端用例 |
| 旧有功能及 UART | Icarus 17/17，指令与程序回归 60 通过、2 跳过 | UART 另经 XSim 验证。`fence_i` 与 `ma_data` 的跳过原因见[程序指南](Programs.md) |
| 内核专测 | 4/4 | 常规用例 99695 拍、87 次 ECALL、81 次恢复对照、22 次任务交接。另检测损坏的 PID 0 栈哨兵、故意翻转的 x8，以及 TX 满、RX 等待、帧错、清错与软复位。测试镜像预置，不经过下载 |
| 引脚级全系统 | 234514998 拍通过 | 434 拍/位。坏 CRC 后完整重传，核对每个指令字和数据字，看到 ACK 后从 0 取指。按键输入验证 `A372 → 237A → A732`。重启后再下载 LED 微程序，观察 `A55A`，模拟 BTNC 返回 READY |
| 实板握手 | 4 个负例均 NAK，随后两次正确下载均首次 ACK | 坏魔数、错长度、半包超时和翻转偏移 8204 的一个比特。软重启后只剩 Shell。系统指令与应用数据共 16384 B，完整帧 16400 B |
| 实板交互 | Shell、blink、sort 同时运行 | 两次 `ps` 间 blink 的 RUNS 从 1 到 3，sort 从 3 到 146。`info` 回读 LED 出现 FFFF 与 0000，SEG 与当前开关值 0001 一致。测到 EBUSY、EPERM、ESRCH、EINVAL，释放后复用 PID 1 |

`build/uart-check/boot-trap.vcd` 只采集交接、最初两次 ECALL 和一轮任务交接等窗口，窗口间有时间跳跃。波形时间单位 1 ps，周期 20 ns。`build/kernel-check/system/` 留有四个专项日志。常规测试在 `build/module-regression` 下逐个以 `iverilog -g2005 -DBATCH_SIM -I../../rtl/include -s <顶层> -o <顶层>.vvp ../../rtl/*/*.v <测试文件>` 编译并用 `vvp` 运行。Vivado 用户可用 `python scripts/run_sim.py`。

**实板观察范围**　第一轮自动验收回读 LED 和 SEG 寄存器。第二轮人工确认了实际闪灯、交错灯型、按键切换排序方向、Rider 暂停与镜像显示。没有逐段遍历数码管，也未在这次人工操作中验证两键同时按下的优先级或 BTNC 强制复位。第三轮正式镜像验证了四槽同时使用和退出回收，ENOSPC 由测试专用任务覆盖。

## 3. 性能数据

串口日志中每项测 5 轮，N 为 64。各轮计数一致，表内周期/次保留小数，Shell 打印整数商。C 为原始周期数，I 为退休数，C₀ 为空循环周期。主指标 C/K 包含循环和测量成本。时间用 C/K 除以 50 MHz 换算。每条命令的含义及校验见[测量方案](SystemValidation.md)。

| 新版命令（CRC32 83F713EB） | K | C | I | C₀ | 周期/次 | µs/次 |
|---|---:|---:|---:|---:|---:|---:|
| `bench sort` | 64 | 9066 | 6484 | 290 | 141.66 | 2.833 |
| `bench syscall` | 64 | 30250 | 20692 | 290 | 472.66 | 9.453 |
| `bench switch` | 128 | 85482 | 59412 | 290 | 667.83 | 13.357 |
| `bench memory` | 64 | 1001 | 727 | 545 | 15.64 | 0.313 |

新版 Shell 对切换开销打印整数商 667。新版内核、应用和链接选项一起变化，不能把差值完全归因于某一项优化。报告应注明对应的镜像版本。

| 初版命令（CRC32 AA62EFDC） | K | C | I | C₀ | 周期/次 | µs/次 |
|---|---:|---:|---:|---:|---:|---:|
| `bench sort` | 64 | 9130 | 6548 | 290 | 142.66 | 2.853 |
| `bench syscall` | 64 | 30506 | 20948 | 290 | 476.66 | 9.533 |
| `bench switch` | 128 | 86506 | 60436 | 290 | 675.83 | 13.517 |
| `bench memory` | 64 | 1001 | 727 | 545 | 15.64 | 0.313 |

切换按单次交接计。以初版为例，每轮 64 次往返对应 128 次交接，`86506 / 128 = 675.828125` 周期，50 MHz 下约 13.517 µs。Shell 用整数除法显示 675，未扣除单列的 290 拍空循环。引脚仿真核对了 320 次计时内往返以及 4 次轮间让出往返。访存按先写再读一个 32 位字计，有效带宽约 25.57 MB/s。基准只覆盖指定循环。协作式内核不能强制中断不让出 CPU 的任务。

## 4. 容量与布线

| 项目 | 结果 |
|---|---|
| 核心 | RV32I + Zicsr，前递开启，静态预测，M 扩展关闭，M 态 |
| Boot | 指令 856/4096 B，常量 20 B，静态栈分析最大调用链 96 B |
| 初版 TinyOS | 指令 6440/8192 B。只读数据 800 B，初值 4 B，BSS 480 B，另有链接对齐 |
| 新版 TinyOS | 指令 7684/8192 B，余 508 B。只读数据 1012 B，初值 4 B，BSS 496 B，静态区末地址（不含）0x25E8。四个任务栈与一个调度栈各 1024 B |
| 时序 | Vivado 2019.1，xc7a35tcpg236-1。50 MHz。WNS +1.443 ns，WHS +0.032 ns，TNS、THS 均为零，6273 个端点无建立和保持违例 |
| 资源 | LUT 2558，FF 2198，BRAM Tile 7，DSP 0。布线 DRC 违例 0 |
| 约束范围 | 无缺时钟寄存器，无未约束的内部最大延迟端点。22 个输入和 28 个输出未设外部同步延迟，包括异步人机输入、串口和显示信号。不能据此声称所有外部 I/O 均已验证时序 |

`build/reports/` 包含时钟、检查、CDC、布线时序、资源和 DRC 报告。最差路径见[时序记录](Timing.md#system-timing)。复建时两份 Boot hex 和两份系统 hex 均逐字节一致，ELF 的符号表含编译器产生的临时目标文件名。请用下载帧和固化镜像核对部署内容。

- 初版系统帧 CRC32 为 `AA62EFDC`。帧 SHA-256 为 `994a5a57d1e967eb0a6d92aeb7507b8e3108cb1bb44ba648fa873fff88d1204f`。
- Rider 的 `.rodata` 为 185 B，帧 SHA-256 为 `3c65e3cb34cfd04173b04c8991e1240c3d39691ac67e23721c8e514a4e433053`。从无构建产物的源码副本重新构建后，两份下载帧均与上板版本逐字节相同。不同工具链或源码可能改变帧内容。
- 本次位流 SHA-256 为 `28d95d3e98083453ef89f8acc2e54b1b8626b0a30d3c2bc8b0ceaaa4d0d2a219`。位流重新实现后应另记版本。
- 本轮实现包含 Codex 生成的 RTL、固件、测试和文档。按课程要求在报告末尾如实披露 AI 的实际使用情况，勿直接沿用早期分工中的独立编写表述。
