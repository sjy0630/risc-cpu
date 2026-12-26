# TinyOS Live 在线加载 C 程序

TinyOS Live v1.2，Basys3，XC7A35T，CPU 50 MHz，UART 115200 8N1。

用电脑编辑 C 源文件并交叉编译。自研 CPU 在 TinyOS 下执行原生 RV32IM 指令。程序返回时，Shell 打印带 PID 的有符号十进制结果。每次更换应用都可保留操作系统和其他后台任务。

首次上板先按[源码和环境准备](#deploy)操作。当前配置与实测见 [v1.2 上板记录](BoardResults.md#live-v12)。[早期 Live 记录](#results)对应关闭 M 扩展的旧位流。内置任务和在线应用共用同一个协作式调度器。

## 两分钟演示

1. 在已经运行 TinyOS Live 的板上用 `.\uart.cmd COM12` 连接。回车看到 `tinyos >`。端口号按实际情况替换。一个串口只开一个窗口。
2. 输入 `ps`。如果只有 Shell，依次输入 `run blink` 和 `run sort`。若它们已经在跑，直接继续。
3. 在空提示符输入 `load software/live/sum.c`，回车（路径可 Tab 补全）。看到 `APP OK` 后输入 `run app`。先看到 PID，再看到 `[PID 3] app = 55`。PID 按空闲槽位分配，可能不同。可反复运行，无须再下载。
4. 拨上 SW3、SW1，其他开关拨下。`sw` 应显示 `0x000A`。在空提示符输入 `load software/live/triangular.c`。执行 `run app` 得到 55。拨下 SW3，保留 SW1，再执行 `run app` 得到 3。第二次调用使用同一段机器码，改变的是硬件输入。
5. 用同一操作加载 `software/live/wait.c` 并执行 `run app`。输入两次 `ps`，检查四个任务和 `app` 的 `YIELDS`。这时 `load` 和第二次 `run app` 均返回 `EBUSY`。用 `kill 3` 停止它，编号按 `ps` 为准。`blink` 和 `sort` 继续运行。

上传由[电脑端终端](../scripts/download.py)处理。它会先在本机完成编译和检查，随后发出 `load`，收到板端 `APP READY` 才发送二进制。增强终端把空提示符下输入的 `load 路径`（支持 Tab 补全本地路径）当作本机上传动作；`Ctrl+L` 现在用于清屏。使用原始串口工具时，若手动发出 `load` 后不发包，超时会得到 `EIO`，旧应用会失效。不要在 `READY` 引导提示符下使用热加载。输入半行时请先结束该行。

### 验证硬件乘除法

在空闲的 `tinyos >` 提示符下输入 `load software/live/arithmetic.c`。收到 `APP OK` 后输入 `run app`，预期回显 `[PID n] app = 457122`，其中 `n` 为分配的任务号。[示例源码](../software/live/arithmetic.c)从 `volatile` 变量读取 12345 和 37，避免编译器直接折叠常量。乘积 456765、整数商 333 和余数 24 相加得到 457122。可在电脑上核对 `mul`、`div` 和 `rem` 指令，反汇编工具的前缀按本机工具链调整。

```sh
python3 scripts/build_app.py software/live/arithmetic.c --out build/arithmetic.app
riscv64-unknown-elf-objdump -d build/arithmetic.elf
```

## 写自己的程序

在电脑上保存一个 `.c` 文件，提供 `int main(void)`。例如读取低 8 位开关，计算从 1 到 n 的和。下面的程序可直接用 [triangular.c](../software/live/triangular.c) 试跑。

```c
#include "apps.h"

int main(void)
{
    int n = req(SWITCH, 0) & 255;
    int sum = 0;
    for (int i = 1; i <= n; ++i) {
        sum += i;
        yield();
    }
    return sum;
}
```

可用 `req(BUTTON, 0)` 读按键，`req(CYCLE, 0)` 读周期计数低 32 位，`req(SLEEP_MS, 50)` 休眠 50 ms。完整调用号和封装见 [abi.h](../software/include/abi.h) 和 [apps.h](../software/include/apps.h)。自定义 app 的串口结果由 Shell 统一打印。`GETC`、`PUTC`、进程管理、重启及直接通过服务写 LED 或数码管均不向 app 开放。

[在线应用编译器入口](../scripts/build_app.py)使用 `-march=rv32im -mabi=ilp32`。32 位整数乘除和取余可直接使用硬件指令。这里的 freestanding C 环境支持函数、数组和全局变量。没有通用 libc、文件系统或进程地址隔离。不要依赖 `printf`、`malloc`、操作系统文件 API 或未实现的指令。只运行自己信任的代码。所有任务处于 M 态，错误指针可以破坏系统，长循环要定期 `yield()` 或休眠。一个从不返回也不让出的任务会阻塞整个系统，包括 `kill`。此时可按 BTNC 重新下载系统。

| 可用资源 | 约束 |
| --- | --- |
| 任务 | 共 4 槽，PID 0 固定 Shell。只有一个在线程序区，最多一个外部 app，可与两个内置后台任务同时运行。无空闲槽返回 `ENOSPC`。 |
| 指令 | 4 KiB，入口 PC `0x4000`，按 4 字节对齐。超出链接上限会报错。 |
| 全局和静态数据 | 2 KiB，包含只读常量、已初始化变量和 BSS。每次启动从快照恢复，重新初始化。 |
| 栈 | 任务栈 1 KiB，保留 16 B 哨兵和 128 B 陷阱帧。触发系统调用时 C 调用链最多占用 880 B，需自行控制深度。 |
| 生命周期 | 结束后可再次启动。运行中拒绝覆盖，终止后可重载。新包校验失败须重新加载。复位或断电后需重新启动系统并加载应用。 |

<a id="deploy"></a>

## 首次部署和复现

### 1. 获取主线源码

TinyOS Live 已合入 `main`。下面的命令创建独立工作目录，已有课程工程可以原样保留。后续命令都在新目录的根路径执行。

```sh
git clone --branch main https://github.com/sjy0630/risc-cpu.git risc-cpu-live
cd risc-cpu-live
git rev-parse HEAD
```

已有仓库且当前在 `main` 时，保存本地改动后执行 `git pull --ff-only origin main`。如果之前只克隆了旧分支，可在原仓库执行下面的命令。第一行让之后的拉取覆盖全部远端分支，保留本地分支和提交。

```sh
git remote set-branches origin '*'
git fetch origin --prune
git switch main
git pull --ff-only origin main
```

若本地有未提交的改动，先保存再切换。遇到分叉时检查本地提交，避免覆盖本地工作。课程版位流缺少独立应用区，早期 Live 位流虽支持 AP01，但关闭了 M 扩展。旧硬件执行到 `MUL` 等指令时会停机。从这些版本升级时，需重新构建 Boot 和位流，按第 3 步通过 JTAG 配置 FPGA。仓库不含生成的位流、ELF 或工具链。

### 2. 编译固件与应用

实测采用 Ubuntu 24.04、RISC-V GCC 13.2.0。Windows 用户可把仓库放在 Windows 磁盘，用默认的 WSL 发行版进入同一个目录运行下列命令。若已有发行版安装的交叉工具链，无需重复安装。最后一行仅用于单独生成示例包，输入 `load 路径` 上传 C 文件时会自动调用编译器。

```sh
sudo apt-get update
sudo apt-get install python3 gcc-riscv64-unknown-elf binutils-riscv64-unknown-elf
python3 scripts/build_system.py
python3 scripts/build_app.py software/live/sum.c --out build/sum.app
```

确认生成 `build/boot/boot_rom.hex`、`build/boot/boot_dmem.hex` 和 `build/system/tinyos.elf`。当前 TinyOS 使用 RV02。仅在板上已配置相匹配的 RV32IM 串口位流、且 Boot 和 RTL 没有变化时，才可跳过第 3 步。

### 3. 配置 FPGA

在已配置 Vivado 2019.1 的终端中执行下列命令。使用干净的 `build/vivado` 目录。第一条命令完成综合、实现、位流和报告生成，第二条通过 JTAG 配置唯一连接的 Basys3。确认 `DONE=1`。本流程不写 Flash，断电后需要重新配置，按 BTNC 复位则只需重新传系统镜像。

```sh
vivado -mode batch -source fpga/scripts/build_uart.tcl
vivado -mode batch -source fpga/scripts/program_uart.tcl
```

### 4. 下载系统并接入 Shell

Windows 直接用 PowerShell 访问串口，按设备管理器中的实际编号更换 `COM12`。`check` 只检查 Python 和 pySerial。下载器等待 Boot 输出 `READY`，发送 RV02，收到 ACK 后进入终端。查看 `TinyOS Live v1.2`、`RV32IM+Zicsr` 横幅及 `tinyos >` 提示符。

```powershell
py -3 -m pip install --target .\build\host pyserial==3.5
.\uart.cmd COM12 check
.\uart.cmd COM12 download
```

Linux 主机有串口访问权限时，可安装 `python3-serial` 后执行 `python3 scripts/download.py --port /dev/ttyUSB1 build/system/tinyos.elf`。设备名请按实际情况替换。WSL 用于交叉编译时仍可把串口留给 Windows 使用。

### 5. 在运行中的系统里更换应用

`load 路径` 的上传由[本机编译入口](../scripts/compile_local.py)和终端配合完成。优先使用本机可用的 RISC-V 裸机 GCC。Windows 找不到原生编译器时调用默认 WSL 发行版。若没有可用的交叉编译器，可用另一台电脑先生成 `.app`。本地编译失败不会向板子发送 `load`，此前的可执行程序仍可运行。

仅重新连接已运行的系统时用 `.\uart.cmd COM12`。路径支持项目相对路径和绝对路径。在 `tinyos >` 输入 `exit` 可退出终端并保留板上任务（Boot/Rider 状态按 `Ctrl+]`）。也可在板上处于空提示符且端口已释放时，单独执行以下命令。

```powershell
.\uart.cmd COM12 load .\software\live\sum.c
.\uart.cmd COM12
# 在串口终端按回车后输入 run app
```

已用 GCC 编译好的 `.app` 可以直接替换命令中的 `.c`。Linux 可用 `python3 scripts/download.py --port /dev/ttyUSB1 --load build/sum.app`，随后用 `--attach` 重新接入。应用从 [app.ld](../software/live/app.ld) 指定的 `main` 开始，在 [build_app.py](../scripts/build_app.py) 中封包。普通桌面可执行文件、裸机 ELF 和 TinyOS 系统 ELF 不能当作在线应用直接上传。

### 常见问题

| 现象 | 检查或恢复操作 |
| --- | --- |
| 串口打开失败 | 关闭占用同一端口的监视器。在当前终端中直接用 `load 路径` 重新上传，另开命令行前先在 `tinyos >` 输入 `exit` 断开（Boot/Rider 按 `Ctrl+]`）。 |
| `load 路径` 无反应 | 使用当前主线的 `uart.cmd` 或 `download.py` 终端（命令由电脑端编辑器拦截）；普通串口助手请先输入 `load` 再发 AP01 包，或使用 `.\uart.cmd COM4 load 文件`。`Ctrl+L` 现在是清屏，不再触发上传。 |
| `load` 返回 `EBUSY` | 输入 `ps`。等原 app 结束或按实际 PID 执行 `kill`，再加载。 |
| `EIO`，随后 `run app` 返回 `EINVAL` | 已进入接收模式但未收齐有效帧。等待提示符后重发整个包。 |
| `ENOSPC` | 四槽已满。先结束一个后台任务，再执行 `run app`。 |
| 只出现 `READY` | 当前仍在 Boot。先下载系统镜像。已出现旧版 TinyOS 但 `help` 没有 `load` 时，应核对配套位流和镜像。 |

<a id="protocol"></a>

## 指令区与加载协议

```mermaid
flowchart TD
    A["电脑编辑 C 文件"] --> B["电脑运行 RISC-V GCC 并生成 AP01"]
    B --> C["TinyOS Shell 接收并校验"]
    C -->|成功| D["run app 建立任务"]
    C -->|失败| E["关闭程序区并返回 EIO"]
    D --> F["FPGA 执行机器码"]
    F --> G["Shell 显示 PID 和返回值"]
```

| 地址或接口 | 作用 |
| --- | --- |
| 指令 `0x10000..0x10FFF` | 4 KiB Boot ROM。启动协议兼容 RV01 的 8 KiB 指令及 RV02 的 16 KiB 指令，两者均配 8 KiB 数据。 |
| 指令 `0x0000..0x3FFF` | TinyOS 的 16 KiB 指令 RAM。Boot 交接后关闭系统写窗。 |
| 指令 `0x4000..0x4FFF` | 在线程序区。加载时可以通过数据地址 `0x10004000..0x10004FFF` 以整字写入。 |
| 数据 `0x0000..0x0FFF` | Boot 常量，禁止覆盖。 |
| 数据 `0x1000..0x17FF`、`0x1800..0x1FFF` | 启动后的 2 KiB 初始快照、2 KiB 工作区。复用 Boot 临时 RAM。 |
| 数据 `0x2000..0x2BFF`、`0x2C00..0x3FFF` | 系统静态数据和五个 1 KiB 栈，包含四个任务栈及一个内核栈。 |
| MMIO `0x40000024` | 0 关闭，1 仅可写，2 仅可取指。只允许从状态 1 切换至 2。 |

系统使用哈佛结构，指令与数据可有相同数值地址。链接时分开安排两个物理存储区，打包器分别检查各区的范围和重叠。硬件实现见 [soc_top.v](../rtl/soc/soc_top.v)，加载见 [load.c](../software/apps/load.c)，调度见 [kernel.c](../software/kernel/kernel.c)。

热加载沿用 115200 8N1。AP01 包头为 16 字节小端 `<4sIII>`，依次为 ASCII 魔数 `AP01`、指令字节数、初始数据字节数、负载 CRC32。负载依次为指令和初始数据。仅初始数据区的尾部零字节可省略，加载器将其补齐。CRC32 与 `zlib.crc32(text + data)` 一致。最大包长 6,160 字节。收到 `APP READY` 后才传包。正常结束返回 `APP OK` 和提示符。接收空闲超过约一秒或校验失败，关闭程序区、排空残留字节、返回 `EIO`。CRC 只检查传输错误，不能验证来源。

`run app` 创建任务时，内核从快照重建所有数据和 BSS，设置 PC、栈指针及返回地址。`main` 的返回值经 `a0` 交给 `EXIT`。内核释放槽位，唤醒 Shell 输出结果，再恢复未完成的命令行。没有常驻的板端 C 编译器。

<a id="results"></a>

## 2026-12-23 实测与报告引用

[实板验收日志](evidence/live-board.txt) 来自 [check_live.py](../scripts/check_live.py)，包括板端回显和主机记录的 ACK 次数、包长、CRC、上传状态及 PASS 判定。[RTL 仿真输出](evidence/live-sim.txt) 单独记录，不能把仿真周期当作板上基准。以下数据对应增强 Shell 之前的 Live 镜像，v1.1 的镜像大小、CRC 和验收记录见 [Shell 手册](Shell.md)，课程版的四任务素数记录仍见 [BoardResults.md](BoardResults.md#four-tasks)。

- Vivado 2019.1 布线后主时钟 20 ns。WNS +1.642 ns，WHS +0.035 ns，TNS、THS 均为 0，DRC 无违规。使用 2,590 个 LUT、2,201 个寄存器、10 个 Block RAM Tile。JTAG 回报 `DONE=1`。只写易失配置。
- 系统镜像 `.text` 8,856 B、`.rodata` 1,116 B、`.data` 4 B、`.bss` 504 B。RV02 CRC32 `B62E68B0`，首次下载收到 ACK。
- 电脑编译的 `sum.c` 含 64 B 机器码，应用包 80 B，CRC32 `42C63B03`。板上重复返回 55。`state.c` 修改静态数据后退出，两次都返回 42。满包用上述求和程序补齐 `EBREAK` 指令至 4 KiB，再附加 2 KiB 零数据和 16 B 包头，共 6,160 B。连续接收后仍返回 55，验证的是满容量传输和启动。
- 破坏 CRC 及只发加载命令不发包，两次均返回 `EIO`。坏包后 `run app` 返回 `EINVAL`，旧代码不可执行。随后 `fib 30` 仍返回 832040。
- `wait.c` 在 PID 3 循环让出 CPU。两次 `ps` 之间，尝试覆盖和重复启动都收到 `EBUSY`，矩阵乘法返回两行 `19 22`、`43 50`，打印 977 cycles。`kill 3` 后恢复三个任务，可重新换程序。
- `triangular.c` 实板自动测试时开关为 `0x0000`，结果 0。上文 10 和 2 的示例为人工操作预期，自动测试不改动实体拨码开关。

| 任务 | 首次 RUNS | 再次 RUNS | 增量 |
| --- | ---: | ---: | ---: |
| Shell | 77300 | 77466 | 166 |
| blink | 11 | 12 | 1 |
| sort | 499 | 563 | 64 |
| app | 1321 | 41928 | 40607 |

计数器记录任务恢复运行次数。四个计数都在增长，表明四任务在一个核上交替推进。`app` 两次的 YIELDS 同样为 1321 和 41928。

```sh
# Ubuntu 或 WSL，先按上文安装 GCC，再安装测试依赖
sudo apt-get install python3-serial iverilog verilator build-essential
python3 scripts/build_system.py
python3 -m unittest discover -s tests/system -p 'test_*.py'
python3 scripts/test_kernel.py
python3 scripts/test_system.py --bad-crc
```

主机 29 项测试通过。内核任务、哨兵、寄存器帧和串口 4 项通过。全量引脚级回归通过，共 337,270,668 周期，12,016 次 trap 与 12,016 次 MRET，含 RV02 损坏镜像恢复、AP01 热加载、重启和 RV01 兼容。

### 独立复测实板

测试脚本从 Boot 的 `READY` 启动，会新建任务、发送错误帧并做恢复测试。先退出串口终端，确认愿意结束板上当前会话后按一次 BTNC。根据串口所在的主机选择一组命令。Windows 示例沿用前文项目内安装的 pySerial。

```powershell
$env:PYTHONPATH="$PWD\build\host"
py -3 -B scripts\check_live.py --port COM12
```

```sh
# Linux 主机，串口名按实机替换
python3 scripts/check_live.py --port /dev/ttyUSB1
```

通过时末行显示 `PASS live loading` 及各测试项。板上保留 Shell、blink、sort 和可重复运行的 sum。重新接入后从 `run app` 继续。测试途中请保持拨码开关稳定，以便比较程序取值与 Shell 读数。

以下散列标识本次上板产物。不同构建时间、路径或工具版本可能改变文件散列，复现时同时核对版本、镜像 CRC、日志及功能结果。

| 本次构建产物 | SHA-256 |
| --- | --- |
| `basys3_top.bit` | `fc8a6b29a6ed6584a9ae808040a2da90ab0ff03491f8f80f5d1382b4d7adbec7` |
| `tinyos.elf` | `de34863b8f23cc0e121f7b7078883dc7196985e56515368ef591e8925ac961fc` |
