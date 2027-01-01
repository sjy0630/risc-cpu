# TinyOS Live 在线加载 C 程序

TinyOS Live v1.5 运行于 Basys3（XC7A35T），CPU 50 MHz，UART 115200 8N1。电脑保存源文件、交叉编译并发送程序包，FPGA 上的单核 CPU 执行原生 RV32IM 代码。四个任务槽中一个常驻 Shell，另三个可同时调度不同的程序。

首次上板请看[部署步骤](#deploy)。本版实测见 [v1.5 分区装载与回收](BoardResults.md#live-v15)。[v1.2 实板记录](BoardResults.md#live-v12)和[早期 Live 记录](#results)对应以前的配置。

## 按名称运行电脑上的程序

增强终端的 `ls` 按名称列出内置程序、电脑上的 C 程序和板上已装入的独立镜像。`ls -l` 显示名称、来源、状态和 PID，详见[串口操作](Shell.md#查看和启动程序)。普通串口助手用 `apps` 查看板上程序。

原 `software/live` 下的示例和链接脚本已移入 [software/programs](../software/programs)。输入 `sum`，按提示输入上限。直接执行 `sum 10` 可得到 `55`。输入 `sort` 可按提示输入 1 至 11 个带符号整数。常驻示例 `dice` 和 `wait` 默认后台运行，用 `kill 名称` 停止。也可配置 `TINYOS_PROGRAMS` 搜索自己的目录。从仅有 Shell 开始执行下列命令。

```text
ls
blink
ls -l
prime 1000000 &
time matmul 1234 5678
ps
```

后台素数统计、前台矩阵乘法和 LED 各占一槽。`time` 从板上创建任务前计至任务退出，包含调度和输出，排除主机编译和上传。若已启动 `swsort`，请先释放一个槽。应用返回后该槽可以立即复用。自动启动会检查编译缓存后上传。若板上保留了手动加载的同名程序，则直接启动板上镜像。使用手动整块装载前，先等所有在线应用结束或按 PID 终止。

## 手动装载演示

`load 路径` 只装入程序，不启动任务。手动加载的程序在退出后保留，`appinfo` 会在 AP03 分区上显示 `keep`。直接输入名称、`run NAME` 或 `time NAME` 均优先使用手动保留的镜像。更新源码后先执行 `unload NAME` 再加载。只需临时运行时，按名称启动即可，已结束的自动加载程序可被后续上传替换。

1. 在已运行 v1.5 的板上用 `.\uart.cmd COM12` 连接，按回车看到 `tinyos >`。按实际端口替换 `COM12`，串口只开一个窗口。
2. 输入 `ps`。若只有 Shell，依次输入 `run blink` 和 `run swsort`。若两者都已启动，直接继续。`run sort` 仍可作为拨码排序任务的旧别名，`sort 9 3 7 1` 则在前台处理四个数字。
3. 输入 `load software/programs/sum.c`，路径可用 Tab 补全。收到 `APP OK` 后输入 `appinfo` 核对名称和大小，再执行 `run app`。先看到 PID，再看到类似 `[PID 3] sum exit 55` 的通知。PID 取决于空闲槽。
4. 拨上 SW3、SW1，其余开关拨下。`sw` 应显示 `0x000A`。执行 `load software/programs/triangular.c`，再执行 `run app`，应得到 55。拨下 SW3，保留 SW1，再运行同一程序，应得到 3。
5. 输入 `load software/programs/wait.c` 并执行 `run app`。输入两次 `ps`，观察四个任务及 `wait` 的 `YIELDS` 增长。运行中重复启动或尝试覆盖会返回 `EBUSY`。用 `restart wait` 重启，再用 `kill wait` 停止。`blink` 和 `swsort` 可继续运行。

这时三个分区均已保留。用 `appinfo` 核对名称，输入 `unload wait` 释放一个分区，再继续下面的设备测试。`kill` 结束任务，`unload` 释放已停止的镜像，均保留电脑上的源文件。

### 验证设备互斥

在 `blink` 和 `swsort` 仍运行时输入 `load software/programs/dice.c`。安装镜像不占用输出设备。此时 `run app` 应返回 `EBUSY`。只执行 `kill blink` 再试，数码管仍被占用，启动仍会失败。此时 `led 0xAAAA` 应成功，说明失败的申请没有占住 LED。

执行 `kill swsort` 和 `run app` 后，用 `gpio` 检查 LED 与 SEG 是否都归 `dice`。按下板上的任一方向键，数码管显示 1 到 6 的点数，LED 点亮相应数量，Shell 打印类似 `[PID 1] dice: 4` 的消息。`kill dice` 释放并清零两项输出。执行 `unload dice`、`unload sum` 和 `unload triangular` 清理测试镜像。中键 BTNC 会复位整机。

### 验证硬件乘除法

输入 `arithmetic`，按提示依次输入 `12345` 和 `37`，也可直接输入 `arithmetic 12345 37`。[示例程序](../software/programs/arithmetic.c)依次显示乘积 456765、整数商 333、余数 24 和总和 457122。可在电脑上核对 `mul`、`div` 和 `rem` 指令，反汇编工具的前缀按本机工具链调整。

```sh
python3 scripts/build_app.py software/programs/arithmetic.c --out build/arithmetic.app
riscv64-unknown-elf-objdump -d build/arithmetic.elf
```

## 写自己的程序

例如把下面的源文件保存为 `software/programs/greet.c`，直接在增强终端执行 `greet risc`、`time greet risc` 或 `greet risc &`。每种方式都在板上执行 `main`，程序无需了解串口协议。

```c
#include "tinyos.h"

int main(int argc, char **argv)
{
    printf("Hello %s, PID %d\n", argc > 1 ? argv[1] : "TinyOS", req(GETPID, 0));
    return 0;
}
```

一般程序默认在前台执行。对持续等待输入或循环运行的程序，可以像 [wait.c](../software/programs/wait.c) 一样，将 `/* tinyos: background */` 单独写在源文件第一行。增强终端识别这条注释后，直接输入程序名就会在后台启动，并拒绝对它使用 `time`。程序仍需定期调用 `yield()` 或休眠，让 Shell 有机会响应 `kill`。

`argv[0]` 是启动时使用的程序名，`argv[argc]` 为空指针。最多 12 个词，整行不超过 255 字节。`tinyos.h` 提供 `putchar`、`puts`、`print_int`、`print_uint`，以及支持 `%d`、`%u`、`%s`、`%c`、`%%` 的精简 `printf`。输出经 `WRITE` 按行或每 48 字节交给 Shell，后台带 PID 和名称前缀。退出前未换行的数据也会交付。返回值为退出码，和打印内容分开。

### 交互参数声明

在 C 源文件第一行单独写入下列注释之一。按名称运行且未提供参数时，增强终端按声明读取输入，检查通过后才请求加载程序。空行或 Ctrl+C 取消本次操作。直接传入参数会跳过提示，程序仍需验证 `argc` 和参数值。普通串口、仅有板上镜像及 `app` 别名均不读取源码注释。

| 首行注释 | 传入程序的参数 |
| --- | --- |
| `/* tinyos: input n=0..10000 */` | 一个十进制整数，含上下限。 |
| `/* tinyos: input a=0..65535 b=1..32767 */` | 按声明顺序逐项输入，在 `argv[1]` 和 `argv[2]` 中读取。 |
| `/* tinyos: input list */` | 同一行输入 1 至 11 个有符号 32 位整数，按空格或逗号分隔，每个数占一个参数。 |
| `/* tinyos: input matrix */` | 按 `matmul` 的格式输入维度和矩阵，依次传入 `M K N A B`。 |

### 拨码开关输入

仍支持 `int main(void)`。下面的 [triangular.c](../software/programs/triangular.c) 读取低 8 位开关并计算从 1 到 n 的和。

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

`req(BUTTON, 0)` 读取按键，`req(CYCLE, 0)` 读取周期计数低 32 位，`req(SLEEP_MS, 50)` 请求休眠 50 ms。调用号和封装见 [abi.h](../software/include/abi.h) 和 [apps.h](../software/include/apps.h)。

### 设备和消息

需要输出时，在源文件顶层声明所需设备。下面这个程序在启动时取得 LED，点亮交替的灯，休眠半秒后退出。内核会把灯清零。

```c
#include "apps.h"

TINYOS_DEVICES(DEV_LED);

int main(void)
{
    int rc = led_write(0xAAAA);
    if (rc < 0) return rc;
    req(SLEEP_MS, 500);
    return 0;
}
```

- `TINYOS_DEVICES(DEV_LED | DEV_SEG)` 声明 LED 和数码管。只需数码管时使用 `DEV_SEG`。编译器将掩码写入 ELF 的 `.tinyos.resources` 段，打包器写入 AP02 或 AP03 头。
- 启动时内核一次性分配全部声明设备。冲突返回 `EBUSY`，没有部分占用。`led_write(v)` 和 `seg_write(v)` 接受 0 到 65535。持有期间可用 `device_release(mask)` 释放并清零部分设备，之后用 `device_acquire(mask)` 重新申请。申请未声明的设备或操作未持有的设备返回 `EPERM`。`req(OWNER, DEV_LED)` 查询持有者 PID，空闲时返回 `ESRCH`。任务退出和 `kill` 会回收仍持有的设备。
- Shell 独占 UART。应用可用 `req(NOTIFY, value)` 发送一条整数消息。每个后台槽只能暂存一条通知，前一条尚未取走时返回 `EBUSY`。正常退出时，退出结果优先于尚未送达的中间消息。需要最终结果时，直接从 `main` 返回该值。`kill` 不产生正常退出通知。参考 [dice.c](../software/programs/dice.c)。
- `GETC`、`PUTC`、`WAIT_EVENT`、任务管理和重启由 Shell 使用。所有代码共享 M 态地址空间，设备权限由系统调用检查。只运行可信程序，避免直接写 MMIO、内核数据或其他任务的栈。

### 运行边界和栈检查

[应用构建脚本](../scripts/build_app.py)使用 `-march=rv32im -mabi=ilp32`。支持函数、数组和全局变量，可用硬件整数乘除与取余。除配套头文件中的精简接口外，没有通用 libc、文件系统、堆分配器或地址空间隔离。

| 资源 | 约束 |
| --- | --- |
| 任务 | 共 4 槽，PID 0 常驻 Shell。最多三个不同 AP03 程序，可与内置任务混用。一个名字同时只能启动一次。 |
| 指令 | AP03 各区容量 2/1/1 KiB，AP01 和 AP02 使用完整 4 KiB，入口见下表。 |
| 全局和静态数据 | AP03 分别为 1024/512/512 B，旧包独占 2 KiB。含常量、已初始化变量和 BSS。每次启动均从本区快照恢复。 |
| 栈 | 每任务 1 KiB，扣除 16 B 哨兵、128 B 陷阱帧及按 16 B 对齐的参数字符串与指针表。上限为 880 B 减参数区，按最长参数预留后为 560 B。 |
| 生命周期 | 结束后可重跑，运行中拒绝覆盖。复位后需要重新启动系统并上传应用。传输失败后的镜像状态取决于[是否已写入首个指令字](#protocol)。 |

**栈检查。** 构建时启用 `-fstack-usage`，检查单函数栈帧及报告中各帧的总量。单帧超过 880 B 时拒绝构建。需要另外核对最深实际调用链和参数占用，尤其是递归、手写汇编和库函数。预编译包不带栈报告。

**调度约定。** 长循环要定期 `yield()` 或休眠。读取拨码和计数器等立即完成的调用会继续运行当前任务。没有时钟抢占，若任务一直不返回也不让出 CPU，Shell 连 `kill` 都无法处理。可按 BTNC 回到 Boot 后重新下载系统。

<a id="deploy"></a>

## 首次部署和复现

### 1. 获取源码

已有 v1.5 工作副本时直接在仓库根目录执行第 2 步。另建目录后检查 `software/programs` 是否存在，确认 `python3 scripts/build_app.py --help` 列出了 `--slot`。早期主线快照可能没有这些功能。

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

以 Ubuntu 24.04 和 RISC-V GCC 13.2.0 为例。Windows 用户可把仓库放在 Windows 磁盘，用默认的 WSL 发行版进入同一个目录运行下列命令。若已有发行版安装的交叉工具链，无需重复安装。最后一行仅用于单独生成示例包，输入 `load 路径` 上传 C 文件时会自动调用编译器。

```sh
sudo apt-get update
sudo apt-get install python3 gcc-riscv64-unknown-elf binutils-riscv64-unknown-elf
python3 scripts/build_system.py
python3 scripts/build_app.py software/programs/sum.c --out build/sum.app
```

确认生成 `build/boot/boot_rom.hex`、`build/boot/boot_dmem.hex` 和 `build/system/tinyos.elf`。当前 TinyOS 使用 RV02。仅在板上已配置相匹配的 RV32IM 串口位流、且 Boot 和 RTL 没有变化时，才可跳过第 3 步。

### 3. 配置 FPGA

在已配置 Vivado 2019.1 的终端中执行下列命令。使用干净的 `build/vivado` 目录。第一条命令完成综合、实现、位流和报告生成，第二条通过 JTAG 配置唯一连接的 Basys3。确认 `DONE=1`。本流程不写 Flash，断电后需要重新配置，按 BTNC 复位则只需重新传系统镜像。

```sh
vivado -mode batch -source fpga/scripts/build_uart.tcl
vivado -mode batch -source fpga/scripts/program_uart.tcl
```

### 4. 下载系统并接入 Shell

Windows 直接用 PowerShell 访问串口，按实际编号更换 `COM12`。`check` 只检查 Python 和 pySerial。下载器等待 Boot 输出 `READY`，发送 RV02，收到 ACK 后进入终端。查看 `TinyOS Live v1.5` 和 `RV32IM+Zicsr` 横幅及 `tinyos >` 提示符。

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
.\uart.cmd COM12 load .\software\programs\sum.c
.\uart.cmd COM12
# 在串口终端按回车后输入 run app
```

用 `--slot` 编译的 AP03 包可直接指定路径，按包中链接的分区上传。整块加载请使用 `.\uart.cmd COM12 load --full 文件`。Linux 可用 `python3 scripts/download.py --port /dev/ttyUSB1 --load build/sum.app --full`，随后用 `--attach` 重新接入。应用从 [app.ld](../software/programs/app.ld) 指定的 `main` 开始，在 [build_app.py](../scripts/build_app.py) 中封包。普通桌面可执行文件、裸机 ELF 和 TinyOS 系统 ELF 不能当作在线应用直接上传。

### 兼容旧版和自定义应用名

```sh
python3 scripts/build_app.py software/programs/sum.c --name add10 --out build/add10.app
python3 scripts/build_app.py software/programs/sum.c --ap01 --out build/sum-legacy.app
```

- 单独使用 `build_app.py` 时默认编译 AP02。执行 `load --full build/add10.app` 后，`run add10` 或 `run app` 都可以启动它。对正在运行的程序，`kill` 和 `restart` 同样接受名称、`app` 或 PID。
- 程序名默认来自 C 源文件名，去掉扩展名后转小写，将连续的非法字符替换为下划线，去掉首尾下划线，空名改为 `live`。数字开头或与保留名冲突时加 `user_` 前缀，最终截取前 13 个字符。`--name` 可显式指定合法名称。重命名已生成的 `.app` 文件不会改变包内名称。
- v1.5 接受 AP01。此类程序始终叫 `app`，没有预分配设备，使用 `run app` 启动。v1.2 只接受 AP01。`--ap01` 与 `--name`、`--slot` 互斥。旧固件仅支持当时的系统调用。
- `run app` 指向最近装入的应用。手动 `load --full` 一个 AP01 或 AP02 包会替换所有分区，任何在线应用仍在运行时都会拒绝这项操作。只需占一个分区时，可先运行 `python3 scripts/build_app.py software/programs/wait.c --slot 1 --out build/wait.app`，再在终端 `load build/wait.app` 和 `run app`。

### 常见问题

| 现象 | 检查或恢复操作 |
| --- | --- |
| 串口打开失败 | 关闭占用同一端口的监视器。在当前终端中直接用 `load 路径` 上传，另开命令行前先用 `exit` 断开，Boot 或裸机 Rider 可按 `Ctrl+]`。 |
| `load 路径` 无反应 | 使用配套的 `uart.cmd` 或 `download.py` 增强终端。普通串口助手需先发送 `load` 并等候 `APP READY`，再发送 AP02 或 AP01 包。`Ctrl+L` 用于清屏。 |
| `load` 返回 `EBUSY` | 用 `ps` 确认是否有应用正在运行，等它退出或用 `kill app` 停止。 |
| `run dice` 返回 `EBUSY` | 用 `gpio` 查 LED 和数码管归属，先停止冲突任务。 |
| `EIO: previous app kept` | 旧镜像仍可用，回到提示符后用 `appinfo` 检查名称，或用 `run app` 重跑。 |
| `EIO: reload app` | 当前目标分区不可用，等待提示符后重传。其他未被覆盖的分区仍可执行。 |
| `ENOSPC` | 任务槽已满，或适合该程序大小的分区已被占用。查看 `ps` 和 `appinfo`，等待或停止相应任务。 |
| 只出现 `READY` | 当前仍在 Boot，先下载系统镜像。 |

<a id="protocol"></a>

## 指令区与加载协议

```mermaid
flowchart TD
    A["电脑编译或读取应用包"] --> B{"本机校验通过？"}
    B -->|否| C["不发送 load"]
    B -->|是| D["发送 load，等待 APP READY"]
    D --> E{"头部合法并收到首个指令字？"}
    E -->|否| F["返回 EIO，保留旧镜像"]
    E -->|是| G["切换写窗，覆盖在线程序"]
    G --> H{"收齐且 CRC 正确？"}
    H -->|否| I["关闭程序区，必须重传"]
    H -->|是| J["返回 APP OK，等待 run"]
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

### AP03 分区与字节布局

| 分区 | 入口 PC | 代码容量 | 快照起点 | 工作数据起点 | 每份数据容量 |
| --- | --- | ---: | --- | --- | ---: |
| 0 | `0x4000` | 2048 B | `0x1000` | `0x1800` | 1024 B |
| 1 | `0x4800` | 1024 B | `0x1400` | `0x1C00` | 512 B |
| 2 | `0x4C00` | 1024 B | `0x1600` | `0x1E00` | 512 B |

`slots` 返回 `SLOTS n`，低三位中的 1 代表对应分区可供自动加载，任务槽已满时返回零。`slots NAME` 返回 `BANKS A E S K`，四个十进制位图依次表示可写分区、空分区、同名镜像和手动保留的分区。整块模式的 K 为 7。单独装入镜像不需要空闲任务槽。

终端优先重用同名的自动镜像，其次选择空分区，最后才会替换其他闲置的自动镜像。同等条件下优先选择小分区，空间不足时再尝试分区 0。手动分区上传使用 `load N NAME keep`，自动上传使用 `load N NAME`。整块上传使用裸串口命令 `load`，占用整个应用区。主机只在收到 `APP READY` 后发包。

AP03 头与 AP02 等长，偏移 0 为 ASCII `AP03`，偏移 16 为 ABI 2，偏移 17 为 `(分区号 << 2) | 设备掩码`。CRC32 从偏移 16 计算至包尾。`load N NAME` 只接受匹配的分区号和名称，板端再次检查长度。打包器按目标地址链接，无运行时重定位。

### AP02 和 AP01 的字节布局

串口使用 115200 8N1。所有整数按小端序编码。主机和板端共同检查指令长度、数据长度以及版本。

| 字节偏移 | 长度 | AP02 | 兼容 AP01 |
| --- | ---: | --- | --- |
| 0 | 4 | ASCII `AP02` | ASCII `AP01` |
| 4 | 4 | 指令长度 C，4 到 4096，须为 4 的倍数 | 相同 |
| 8 | 4 | 初始数据长度 D，0 到 2048 | 相同 |
| 12 | 4 | `zlib.crc32(meta + text + data)` | `zlib.crc32(text + data)` |
| 16 | 1 | ABI 版本 1 | 此处开始指令 |
| 17 | 1 | 设备位图，bit 0 对应 LED，bit 1 对应 SEG，其余为 0 | 无此字段 |
| 18 | 14 | 程序名，ASCII，NUL 结束并补零 | 无此字段 |
| 32 或 16 | C + D | 从 32 起，先指令后初始数据 | 从 16 起，先指令后初始数据 |

AP02 头按 Python `struct` 的 `<4sIII16s` 排列。`meta` 对应偏移 16 到 31，内部布局为 `<BB14s`。AP02 与 AP03 名称须匹配 `[a-z][a-z0-9_]{0,12}`，完整保留名见 [build_app.py](../scripts/build_app.py) 的 `RESERVED`。AP01 头为 `<4sIII`。AP02 包长为 36 到 6176 B，AP01 包长为 20 到 6160 B。CRC32 从偏移 16 开始覆盖至包尾。

只可省略初始数据末尾的零字节。加载器将相应分区的数据快照补零，将未用指令区填成 `EBREAK`。`appinfo` 显示的 `data` 是包内初始数据长度，不代表运行时静态内存总占用。

### 安装失败时保留什么

1. 本机编译或校验失败时，不会向板子发送 `load`。运行中的在线程序会使板端拒绝覆盖并返回 `EBUSY`。
2. 板端进入 `APP READY` 后逐字节接收，等待下一个字节的时限约为 1 秒。包头错误、ABI 或名称无效、接收超时等错误若发生在**写入首个完整指令字之前**，旧应用仍可运行。即使收到新程序的前 1 到 3 个指令字节，旧指令区仍保持原样。
3. 第一个指令字到齐后，加载器使相交的旧镜像失效并开启写窗，此后校验失败需要重传。整个硬件应用区共用 LOAD 和 EXEC 模式，上传时暂停调度在线任务，内置任务继续。接收结束后恢复其他有效分区。失败时排空残留输入，连续静默约 50 ms 后返回 `EIO`，主机不自动重试。
4. 收齐且校验通过后开启取指并发布镜像信息，返回 `APP OK`。`run 名称` 或 `run app` 创建任务，内核从快照恢复工作区和 BSS，设置 PC、栈指针及返回地址。`main` 的返回值经 `a0` 交给 `EXIT`，内核向 Shell 提交退出事件并回收设备。Shell 显示结果，再恢复未提交的输入行。

<a id="results"></a>

## 2026-12-23 实测与报告引用（历史版本）

以下日志、表格和散列来自当时的 AP01 固件，加载、调度及失败恢复与 v1.5 不同。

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

以下散列标识 2026-12-23 的上板产物。不同构建时间、路径或工具版本可能改变文件散列，复现时同时核对版本、镜像 CRC、日志及功能结果。

| 当时的构建产物 | SHA-256 |
| --- | --- |
| `basys3_top.bit` | `fc8a6b29a6ed6584a9ae808040a2da90ab0ff03491f8f80f5d1382b4d7adbec7` |
| `tinyos.elf` | `de34863b8f23cc0e121f7b7078883dc7196985e56515368ef591e8925ac961fc` |

## 独立复测实板

测试脚本从 Boot 的 `READY` 启动，会新建任务、发送错误帧并做恢复测试。先退出串口终端，确认愿意结束板上当前会话后按一次 BTNC。根据串口所在的主机选择一组命令。Windows 示例沿用前文项目内安装的 pySerial。

```powershell
$env:PYTHONPATH="$PWD\build\host"
py -3 -B scripts\check_live.py --port COM12
```

```sh
# Linux 主机，串口名按实机替换
python3 scripts/check_live.py --port /dev/ttyUSB1
```

通过时末行显示 `PASS live loading`。v1.5 脚本还会验证分区任务和前后台调度。结束后保留 Shell、blink、swsort 和可重复执行的 sum。再次连接可用 `run app` 重跑板上的 sum。测试中请保持拨码开关稳定。
