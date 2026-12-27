# TinyOS Live v1.5 用户手册

**适用平台**　Basys3 开发板 · RV32IM + Zicsr · 50 MHz · UART 115200 8N1

本手册使用 Windows PowerShell 和项目配套的增强终端。首次使用请从第 1 章开始。命令、快捷键和错误码见附录。

## 目录

- [1 系统连接与启动](#guide-01)
- [2 终端操作与任务管理](#guide-02)
  - [任务状态与多任务操作](#guide-02b)
- [3 内置程序与示例应用](#guide-03)
- [4 C 应用程序开发](#guide-04)
- [5 应用编程接口](#guide-05)
- [6 应用加载与资源管理](#guide-06)
  - [预编译应用与后台任务](#guide-06b)
- [7 故障排除](#guide-07)
- [附录 A　命令速查表](#guide-a)
- [附录 B　快捷键与错误码](#guide-b)

<a id="guide-01"></a>

## 1 系统连接与启动

### 1.1 使用条件

准备 Basys3 开发板、支持数据传输的 USB 线和配套的 RV32IM 串口启动位流 `basys3_top.bit`。计算机需安装 Vivado 硬件管理器、Python 3.9 或更高版本及 pySerial。运行 C 源文件另需本机或 WSL 中的 RISC-V 裸机 GCC。下载系统前请确认 `build/system/tinyos.elf` 已生成。若仅缺系统镜像，在已配置编译器的 WSL 中进入项目根目录，执行 `python3 scripts/build_system.py`。从源码仓库开始时，先按[部署步骤](LiveC.md#deploy)生成位流和镜像。

用 USB 线连接开发板的 PROG/UART 接口并接通电源。在 Vivado 中选择 Hardware Manager → Open Target → Auto Connect。选中 XC7A35T，执行 Program Device，选择配套位流并确认 DONE 指示灯亮。开发板已运行 TinyOS 时可跳过配置。

### 1.2 连接串口

在包含 `uart.cmd` 的项目根目录打开 PowerShell。下例使用 COM12，请替换为实际端口。若有多个端口，可比较连接开发板前后的列表。关闭占用该串口的其他窗口。

```powershell
[System.IO.Ports.SerialPort]::GetPortNames()
.\uart.cmd COM12 check
.\uart.cmd COM12
```

`check` 仅检查 Python 和 pySerial。连接后按一次回车，按下表处理。手册中标为 TinyOS 的命令均在 `tinyos >` 后输入，无需键入提示符。

| 终端显示 | 含义 | 下一步 |
| --- | --- | --- |
| `tinyos >` | 系统正在运行 | 直接执行第 1.3 节的检查。 |
| `READY` | 等待系统镜像 | 按 Ctrl+] 断开，在 PowerShell 执行下方命令。 |
| `APP READY` | 等待应用程序包 | 若正在上传，请等待完成。误入时等待超时后返回提示符。 |

```powershell
.\uart.cmd COM12 download
```

### 1.3 启动检查

下载成功后自动进入增强终端。输入 `version` 应显示 `TinyOS Live v1.5`。输入 `ps`，首次启动应仅列出 PID 为 0 的 `shell`。执行 `echo OK` 应回显 `OK`。运行 `ls` 可检查计算机上的示例是否可见。

### 1.4 断开连接与复位

`exit` 退出终端并保留板上任务。在启动引导界面也可按 Ctrl+] 断开。重新连接时使用第 1.2 节的连接命令。

> **注意**　`reboot` 和开发板中键 BTNC 会终止全部任务并清除应用镜像。看到 `READY` 后重新下载系统。断电后还需重新配置 FPGA。

<a id="guide-02"></a>

## 2 终端操作与任务管理

### 2.1 联机帮助与系统信息

增强终端由项目的 `uart.cmd` 启动。普通串口助手使用 115200 波特、8 位数据、无校验、1 位停止位、无流控。两者均可发送板端命令。增强终端还支持查找程序、按提示输入参数、编译上传和快捷键。

| 命令 | 用途 |
| --- | --- |
| `help` | 查看命令总览。增强终端还列出本地程序。普通串口中用 `help led` 等形式查板端命令。 |
| `help load`、`help ls` | 按命令名查看用法。内置任务的启动格式见 `help run`。 |
| `help prime`、`help matmul` | 按程序名查看输入格式。自定义程序可获得通用启动提示。 |
| `help keys` | 查看增强终端快捷键。完整键表见附录 B。 |
| `info`、`version` | 查看处理器、调度、存储及外设概况，或单独查询系统版本。 |
| `uptime`、`echo hello` | 查看本次启动已运行的秒数，或检查文本回显。 |

### 2.2 程序查找

| 命令 | 显示内容 |
| --- | --- |
| `ls`、`ls -l` | 合并显示可用程序。加 `-l` 后显示来源、状态及任务号。仅增强终端支持。 |
| `apps` | 增强终端分列本地与板上程序。普通串口助手只列板上程序。 |
| `appinfo` | 查看已加载的应用名称、分区、代码及数据大小、校验值和运行状态。 |

`SOURCE` 为 `builtin` 表示内置程序，`PC` 表示本地存在源码，`board` 表示只在板上找到镜像。`STATUS` 为 `available` 表示可选，`loaded` 表示已加载且空闲，`running` 表示正在运行。`loaded` 不保证源码与镜像一致。

### 2.3 前台、后台与计时

| 命令示例 | 执行方式 |
| --- | --- |
| `fib` 或 `fib 30` | 无参数时按提示输入 30，或直接传参。前台输出 `832040` 后返回提示符。 |
| `prime 1000000 &` | 后台启动并返回 PID。`&` 前须有空格。只输入 `prime &` 可先填写上限。 |
| `run prime 1000000` | 以后台方式运行。`run app 30` 则把 30 传给当前镜像。 |
| `time fib 30` | 显示结果、周期数和微秒数。含调度和输出，不含参数输入、编译和上传。 |

使用英文输入法。按提示输入时，出错可重填当前项，空行或 Ctrl+C 取消。直接提供参数时跳过提示。`time` 仅用于前台。普通串口助手只能运行内置任务和已加载程序，需直接提供参数。

一般命令最长 63 个 ASCII 字符。`load`、`run`、`time` 和用户程序的命令行最长 255 个字符。

<a id="guide-02b"></a>

### 2.4 任务列表与状态

系统有四个任务槽。Shell 固定占用 PID 0，其余三个槽供应用和内置任务共用。同一程序同时只能有一个实例。`ps` 显示一次快照，`top` 每秒刷新一次。按 q 或 Ctrl+C 退出刷新。

| 字段 | 含义 |
| --- | --- |
| `PID`、`NAME` | 任务号和程序名。PID 可复用，操作前应重新核对。 |
| `STATE` | 当前状态。空闲槽（`FREE`）不显示。 |
| `RUNS` | 任务获得处理器执行机会的累计次数。 |
| `YIELDS` | 主动让出处理器的累计次数。休眠 0 毫秒计入，正时长休眠不计入。 |

例如，`3/4 used` 表示四个槽已占用三个，还能启动一个任务。`RUNS` 和 `YIELDS` 是计数值，不能直接换算为 CPU 占用率。

| 状态 | 含义 |
| --- | --- |
| `READY`、`RUNNING` | 任务已就绪，等待调度，或正在处理器上执行。 |
| `SLEEP` | 任务正在定时休眠，到期后重新就绪。 |
| `WAIT_RX`、`WAIT_TX` | Shell 正在等待输入或事件，或等待串口可发送。 |
| `WAIT_OUT` | 应用正在等待 Shell 取走输出，随后可继续运行。 |

### 2.5 停止与重启

`kill wait` 或 `kill 2` 终止指定任务，释放设备。`restart wait` 或 `restart 2` 使用原镜像和原参数重新启动仍在运行的任务。新任务的计数重新开始，PID 可能改变。已结束的程序应按名称重新运行。

> **排序命令**　`run sort`、`kill sort`、`restart sort` 指向拨码排序任务 `swsort`。数字排序用 `sort` 或 `sort &`，如需管理后台数字排序任务，请按 PID 操作。

### 2.6 多任务操作示例

用 `ps` 确认只有 Shell 在运行，用 `gpio` 确认 LED 空闲。按顺序执行以下命令。遇到 `top` 时先观察两次刷新，按 q 返回提示符，再输入后续命令。

```tinyos
blink
wait
top
restart wait
kill wait
kill blink
ps
```

`blink` 周期性切换 LED，`wait` 的 `YIELDS` 持续增加。停止两个任务后应恢复为 `1/4 used`。`kill` 只结束任务，卸载应用镜像需使用 `unload`，见第 6 章。

<a id="guide-03"></a>

## 3 内置程序与示例应用

### 3.1 板载外设与内置任务

`sw` 读取拨码开关。`gpio` 显示开关、按键、LED、数码管和设备归属。LED 空闲时，可用 `led 0xAAAA` 点亮交替灯位，用 `led 0x0` 熄灭。参数使用小写前缀 `0x` 和 1 至 4 位十六进制数。

| 内置任务 | 操作 | 独占设备 |
| --- | --- | --- |
| `blink` | 每 500 毫秒切换 LED。用 `kill blink` 停止。 | LED |
| `swsort` | 显示拨码值。上键切换排序，左键选升序，右键选降序。 | 数码管 |
| `rider` | 跑马灯。上键暂停或继续。SW0 加速，SW1 镜像，SW2 启用拖尾。 | LED、数码管 |

普通串口助手在上述名称前加 `run`。仅拨起 SW15 和 SW0，启动 `swsort`。初始显示 `8001`。依次按下并松开上、右、左键，应显示 `0018`、`8100`、`0018`。执行 `kill swsort` 释放数码管。

### 3.2 计算程序

在增强终端只输入程序名，按提示逐项输入参数。也可直接执行表中的命令。

| 命令 | 输入要求 | 结果 |
| --- | --- | --- |
| `sum 100`、`demo 100` | 计算 1 到 n 的和，n 为 0 至 10000 | `5050` |
| `fib 30` | 数列下标 0 至 47 | `832040` |
| `prime 1000` | 统计不超过给定上限的素数，上限 0 至 1000000 | `168` |
| `sort 12 -3 7` | 1 至 11 个有符号 32 位整数 | `-3 7 12` |
| `arithmetic 17 4` | a 为 0 至 65535，b 为 1 至 32767 | 积 68、商 4、余数 1、总和 73 |
| `matmul 1234 5678` | 两个 2×2 矩阵，元素按行排列 | 两行 `19 22` 和 `43 50` |

`matmul` 或 `mm` 先输入 `M K N`，各为 1 至 32。再输入 A 的 M 行，每行 K 个数，以及 B 的 K 行，每行 N 个数。复现上表示例时逐行输入 `2 2 2`、`1 2`、`3 4`、`5 6`、`7 8`。交互时可用空格或逗号分隔，转换后的命令最长 255 字节。

### 3.3 其他示例

`hello` 输出 `Hello, TinyOS!`。`state` 每次返回 42。`switches` 读取 16 位拨码，`triangular` 取低 8 位为 n 并求和。仅打开 SW3 和 SW1 时，两者分别返回 10 和 55。

启动 `dice` 后按开发板任一方向键，LED 和数码管显示 1 至 6 的点数。用 `kill dice` 停止。`wait` 用于观察任务调度，操作见第 2.6 节。

<a id="guide-04"></a>

## 4 C 应用程序开发

### 4.1 源文件与程序入口

将单个 `.c` 文件放入 `software/programs`。名称不含扩展名最长 13 个字符，以小写字母开头，只能包含小写字母、数字和下划线，不得与命令、内置程序、`shell` 或 `app` 重名。无参数入口为 `int main(void)`。

### 4.2 交互式累加程序

将以下代码保存为 `sumto.c`。终端按首行声明提示输入，计算机编译并上传程序，开发板执行计算。直接传参或使用普通串口时没有提示，程序仍须检查参数。

```c
/* tinyos: input n=0..10000 */
#include "tinyos.h"

int main(int argc, char **argv)
{
    unsigned n = argc == 2 ? tiny_decimal(argv[1], 10000) : ~0u;
    if (n > 10000) {
        puts("usage: sumto 0..10000");
        return 1;
    }

    unsigned sum = 0;
    for (unsigned i = 1; i <= n; ++i) {
        sum += i;
        if (i % 64 == 0) yield();
    }

    print_uint(sum);
    putchar('\n');
    return 0;
}
```

输入 `sumto`，按提示输入 `100`，应输出 `5050`。直接输入 `sumto 100` 可得到相同结果。保存源码后无需重建系统。若手动保留了旧镜像，请先执行 `unload sumto`。

### 4.3 交互参数声明

在源文件首行单独写一条声明。整数范围包含上下限。字段名以英文字母开头，可含字母、数字和下划线，最长 20 个字符。数值范围限有符号 32 位整数。

| 首行注释 | 参数传递方式 |
| --- | --- |
| `/* tinyos: input n=0..10000 */` | 提示输入 n，结果在 `argv[1]`。 |
| `/* tinyos: input a=0..99 b=1..99 */` | 依次输入 a、b，按声明顺序传入。 |
| `/* tinyos: input list */` | 同一行输入 1 至 11 个整数，每个数占一个参数。 |
| `/* tinyos: input matrix */` | 逐行输入，依次传入 M、K、N、A、B，格式见附录 A。 |

`argv[0]` 是程序名，`argc` 包含程序名。最多传入 11 个参数，整行最长 255 字节。`tiny_decimal` 仅解析无符号十进制数。处理带符号输入时可参考 `sort.c`。

<a id="guide-05"></a>

## 5 应用编程接口

### 5.1 参数解析与输出

| 函数 | 功能与限制 |
| --- | --- |
| `tiny_decimal(s, limit)` | 将非空十进制字符串转换为无符号整数。输入无效或超过上限时返回 `~0u`。上限应小于无符号整数最大值。 |
| `putchar(c)`、`tiny_write(s)`、`puts(s)` | 分别输出一个字符、字符串或一行文字。只有 `puts` 自动换行。 |
| `print_int(n)`、`print_uint(n)` | 以十进制输出有符号或无符号整数，不自动换行。 |
| `printf(fmt, ...)` | 支持 `%d`、`%u`、`%s`、`%c` 和 `%%`。不支持宽度、精度、十六进制或浮点格式。 |

普通输出通过 Shell 发送。换行或累计 48 字节时交付，退出时发送剩余数据。前台正常结束应返回 0，非零退出状态另行显示。后台输出带 PID 和程序名。

### 5.2 任务与计时

| 接口 | 功能 |
| --- | --- |
| `req(GETPID, 0)` | 读取当前任务号。 |
| `yield()` | 主动让出处理器，允许其他就绪任务运行。 |
| `req(SLEEP_MS, ms)` | 休眠 1 至 60000 毫秒。传入 0 等同于 `yield()`。 |
| `req(CYCLE, 0)` | 读取处理器周期计数的低 32 位。50 MHz 下每微秒 50 个周期。 |
| `req(INSTRET, 0)` | 读取已完成指令计数的低 32 位。 |
| `req(NOTIFY, value)` | 发送整数通知。上一条通知尚未取走时返回 `EBUSY`。 |

计数器统计整个处理器的活动。测量短时间间隔时，将两次读数转换为 `unsigned` 后相减。周期计数的低 32 位约每 85.9 秒回绕一次。

### 5.3 外设访问

| 接口 | 功能与取值 |
| --- | --- |
| `req(SWITCH, 0)` | 读取 16 位拨码值，最低位对应 SW0。 |
| `req(BUTTON, 0)` | 读取方向键状态。上、下、左、右的位掩码依次为 1、2、4、8。 |
| `led_write(v)`、`seg_write(v)` | 写入 0 至 65535。数码管按十六进制显示，写入十进制 42 时显示 `002A`。 |
| `req(OWNER, DEV_LED)` | 查询 LED 的持有者 PID。设备空闲时返回 `ESRCH`。查询数码管时使用 `DEV_SEG`。 |
| `device_release(mask)` | 清零并释放指定输出设备。 |
| `device_acquire(mask)` | 重新申请已声明的设备。若设备被占用，返回 `EBUSY`。 |

<a id="guide-06"></a>

## 6 应用加载与资源管理

### 6.1 加载方式与容量

任务槽用于运行程序，应用分区用于存放镜像。执行 `load 路径` 只装入镜像，看到 `APP OK` 后再输入名称运行。任务结束时释放任务槽，手动保留的镜像仍占用分区。

| 操作 | 适用场景 | 后续行为 |
| --- | --- | --- |
| `fib 30` | 日常运行或调试源码 | 普通启动自动选区，闲置镜像可被替换。 |
| `load software/programs/fib.c` | 保留应用，最多并存三个 | `appinfo` 标记 `keep`。优先运行保留镜像。 |
| `load --full 路径` | 大程序或 AP01、AP02 包 | 先停止动态应用。将替换所有分区镜像。 |

| 分区 | 代码上限 | 静态数据上限 | slots 对应值 |
| --- | --- | --- | --- |
| 0 | 2048 B | 1024 B | 1 |
| 1、2 | 每区 1024 B | 每区 512 B | 分别为 2、4 |
| 独占应用区 | 4096 B | 2048 B | 占用全部分区 |

`slots` 显示可用分区对应值之和。`SLOTS 7` 表示全部可用，`SLOTS 6` 表示只有分区 1 和 2 可用。`SLOTS 0` 表示任务槽已满或没有可写分区。有空闲任务槽时仍可运行保留的程序。

用 `slots fib` 可进一步检查分区。返回的 `BANKS A E S K` 中，四个数依次表示可写、空闲、与 fib 同名、手动保留的分区，均按上表求和。手动加载只要求有可写分区。

### 6.2 分区加载与卸载示例

从仅有 Shell 运行的状态开始。若 `appinfo` 仍列出旧镜像，先用 `unload 名称` 逐个卸载。执行下列命令时，确认 `appinfo` 列出的 fib、wait、state 分别占用分区 2、1、0。

```tinyos
load software/programs/fib.c
load software/programs/wait.c
load software/programs/state.c
appinfo
fib 10
wait
kill wait
unload wait
slots
```

`fib 10` 输出 55。`kill wait` 仅结束任务。`unload wait` 释放分区 1，随后应显示 `SLOTS 2`。继续执行 `unload fib` 和 `unload state` 即可恢复三个空闲分区。卸载不删除计算机上的文件。

### 6.3 更新已保留的程序

修改源码后，用 `ps` 判断是否须先停止任务。如已保留旧版，先执行 `unload fib`。输入 `fib 30` 试运行新版，或用 `load software/programs/fib.c` 重新保留镜像。

<a id="guide-06b"></a>

### 6.4 预编译应用与镜像别名

上传 `.app` 文件无需编译器。用 Tab 补全路径，含空格的路径可加双引号。程序名取自包内信息。

| 文件类型 | 在增强终端中执行 | 启动与卸载 |
| --- | --- | --- |
| AP03，生成时指定 `--slot` | `load build/fib.app` | 只能装入指定分区。执行 `fib 30`，结束后用 `unload fib`。 |
| AP02，默认具名包 | `load --full build/sum.app` | 用包内名称运行，如 `sum 100`。用 `unload sum` 释放全部分区。 |
| AP01，旧版无名包 | `load --full build/old.app` | 用 `app` 或 `run app` 启动，用 `unload app` 卸载。 |

仓库提供源文件。使用交叉编译器时，从仓库根目录执行以下命令，分别生成上表的 AP03、AP02 和 AP01 示例。

```sh
python3 scripts/build_app.py software/programs/fib.c --slot 2 --out build/fib.app
python3 scripts/build_app.py software/programs/sum.c --out build/sum.app
python3 scripts/build_app.py software/programs/sum.c --ap01 --out build/old.app
```

`app` 指向当前镜像，上传或卸载后可能改变。多镜像并存时优先使用程序名。用别名时请直接传参，如 `app 30`。

### 6.5 处理器与内存限制

RV32IM 支持整数乘除与取余，无硬件浮点单元。`int` 和指针均占 4 字节。系统无完整 C 标准库、堆或文件系统，不支持 `scanf`。任务间无内存隔离，请仅运行可信程序。

全局变量、静态变量和字符串常量占用静态数据区。每个任务的栈为 1024 B，按最大参数量预留后，调用链约可用 560 字节。独占加载也不会扩大栈。避免大型局部数组和深递归。

### 6.6 后台任务与设备分配

保存为 `software/programs/mirror.c`。在 LED 空闲时输入 `mirror`，程序按首行声明在后台运行，LED 随拨码变化。用 `kill mirror` 停止。

```c
/* tinyos: background */
#include "tinyos.h"

TINYOS_DEVICES(DEV_LED);

int main(void)
{
    for (;;) {
        unsigned sw = (unsigned)req(SWITCH, 0);
        int rc = led_write(sw);
        if (rc < 0) return rc;
        req(SLEEP_MS, 10);
    }
}
```

LED 和数码管为独占设备。需要两者时，在函数外声明 `TINYOS_DEVICES(DEV_LED | DEV_SEG);`。退出时系统自动释放并清零。长循环须定期调用 `yield()` 或休眠，否则 Shell 也无法执行 `kill`。

<a id="guide-07"></a>

## 7 故障排除

### 7.1 连接与启动

| 现象 | 检查与处理 |
| --- | --- |
| 未列出串口或无法打开 | 检查电源、USB 数据线和驱动。重新查询端口号，关闭同一端口的其他窗口。 |
| `check` 失败 | 确认 Python 版本不低于 3.9。若缺少 pySerial，在项目根目录执行下方安装命令。 |
| 无提示符或显示乱码 | 按回车，核对端口及 115200 8N1 配置。确认 DONE 亮，使用配套串口启动位流。 |
| 持续显示 `READY` | 系统镜像尚未下载。按 Ctrl+] 断开，按第 1.2 节执行下载命令。 |
| 无法使用 `unload` | 用 `version` 检查固件。v1.4 可配合新版终端交互输入，分区保留和卸载需要 v1.5。 |

```powershell
py -3 -m pip install --target .\build\host pyserial==3.5
```

### 7.2 程序查找与更新

| 现象 | 检查与处理 |
| --- | --- |
| `ls` 返回 `EINVAL` | 使用项目中的 `uart.cmd` 重新连接。普通串口助手只能用 `apps` 查板上程序。 |
| 新建文件后找不到程序 | 核对启动终端的项目目录、`software/programs` 和真实扩展名。检查是否误存为 `.c.txt`。 |
| 未出现输入提示 | 使用新版增强终端，只输入名称。检查本地源码首行声明。`app` 别名和仅有板上镜像的程序须直接传参。 |
| 仍运行旧程序 | 用 `appinfo` 查保留镜像。任务结束后执行 `unload 名称`。检查是否存在同名文件。 |
| `Local compilation failed` | 先查看第一条编译错误。确认本机或默认 WSL 发行版可访问源码和 RISC-V 裸机 GCC。 |
| 加载失败或通信超时 | 等待提示符恢复。`previous app kept` 表示旧镜像保留。`reload app` 表示需重新加载。 |

`TINYOS_PROGRAMS` 指定的目录按顺序优先于 `software/programs`。在启动终端的 PowerShell 中执行 `$env:TINYOS_PROGRAMS` 查看设置。Windows 下多个目录以分号分隔。

在 Ubuntu 或 WSL 的 Ubuntu 中，可用以下命令安装工具。已有编译器但脚本找不到时，将 `RISCV_GCC` 设为编译器可执行文件的完整路径。

```sh
sudo apt-get update
sudo apt-get install python3 gcc-riscv64-unknown-elf binutils-riscv64-unknown-elf
```

### 7.3 系统无响应

运行 `top` 时按 q 退出。前台计算期间请等待程序返回。能输入命令时，用 `ps` 核对后台任务，再按 PID 停止。

> **复位前确认**　若任务持续占用处理器，Shell 将无法响应。按 BTNC 会终止全部任务并清除镜像。看到 `READY` 后按 Ctrl+] 断开，再按第 1.2 节下载系统。

<a id="guide-a"></a>

## 附录 A　命令速查表

方括号内为可选项。NAME 为程序名，PID 为任务号，PATH 为本地路径。输入时替换占位符并省略方括号。仅增强终端提供的操作在表中标明。

### A.1 系统与终端

| 命令 | 用途与示例 |
| --- | --- |
| `help [主题]` | 查询帮助，如 `help load`、`help prime`。`help keys` 仅增强终端支持。 |
| `info`、`version`、`uptime` | 查看系统概况、固件版本和运行秒数。 |
| `echo TEXT` | 回显文本，如 `echo hello`。 |
| `history`、`clear` | 增强终端列出本次会话最近 100 条历史命令，或清屏并保留历史。 |
| `exit`、`reboot` | `exit` 仅断开增强终端。`reboot` 清空任务和应用并返回引导程序。 |

### A.2 程序与任务

| 命令 | 用途与示例 |
| --- | --- |
| `ls [-l]`、`apps`、`appinfo` | 增强终端用 `ls -l` 查来源和状态。`apps` 列程序，`appinfo` 查镜像。 |
| `slots [NAME]`、`unload NAME` | 查看分区可用值，或释放空闲镜像。`unload app` 作用于当前镜像。 |
| `load [--full] PATH` | 增强终端加载文件。省略选项使用分区，`--full` 替换全部镜像。 |
| `NAME [参数]`、`time NAME [参数]` | 前台执行或计时，如 `fib 30`、`time fib 30`。`app` 代表当前镜像。 |
| `run NAME [参数]`、`NAME [参数] &` | 后台执行，如 `run app 30` 或 `prime 1000 &`。不要同时使用两种写法。 |
| `ps`、`top` | 列出任务。增强终端用 `top` 持续刷新，按 q 退出。 |
| `kill NAME`、`restart NAME` | 停止或重启现有任务。名称可替换为 PID，如 `kill 2`、`restart 2`。 |
| `mm`、`matmul M K N A B` | 增强终端用 `mm` 或 `matmul` 逐行输入。`matmul A B` 计算 2×2 矩阵乘积，`matmul N A B` 用于 N 阶方阵。 |

矩阵按行排列。每个元素均为 0 至 9 时可连写，否则用逗号分隔。`matmul 1 2 1 1,-2 3,4` 的结果为 −5。`Compute` 统计逐行计算周期，`time` 另计任务创建、输出和调度。

### A.3 外设与基准测试

| 命令 | 用途与示例 |
| --- | --- |
| `gpio`、`sw`、`led 0xFFFF` | 查外设和设备归属、读拨码、设置 LED。 |
| `blink`、`swsort`、`rider` | 增强终端可直接启动。普通串口助手使用 `run blink` 等形式。 |
| `bench 模式` | 仅保留 Shell 后运行。`sort` 测排序，`syscall` 测系统调用，`switch` 测切换，`memory` 测内存读写。 |

`bench switch` 输出五轮结果。`C` 为周期数，`I` 为完成的指令数，`C0` 为空循环参考周期。确认 `CHECK` 均为 `OK`。`cycles/op` 按 `C/K` 取整，列出最小值、中位数和最大值。

<a id="guide-b"></a>

## 附录 B　快捷键与错误码

### B.1 增强终端快捷键

| 按键 | 功能 |
| --- | --- |
| Enter、Tab | 提交命令。Tab 补全命令、程序名或加载路径，连按两次列出候选项。 |
| ↑ / ↓ | 浏览历史。先输入前缀再按 ↑ 可筛选。按 ↓ 回到最新一项后再按一次可恢复草稿。 |
| ← / →、Home / End | 移动光标或跳到行首、行尾。Ctrl+A 和 Ctrl+E 也可跳到行首和行尾。 |
| Backspace、Delete、Ctrl+W | 删除光标前字符、当前字符或前一个单词。 |
| Ctrl+R、Esc | 搜索历史，再按 Ctrl+R 查找更早的匹配。按 Enter 取回编辑，再按一次执行。Esc 退出搜索。 |
| Ctrl+U、Ctrl+L | 清空输入行，或清屏并重绘当前输入。 |
| Ctrl+C、q | Ctrl+C 取消编辑、搜索或参数输入。`top` 中两者均可退出刷新。Ctrl+C 不能终止板上任务。 |
| Ctrl+] | 断开串口连接。适用于引导程序、裸机 Rider 和普通命令行。 |

### B.2 错误码与处理方法

下表的数值是系统调用的返回值。Shell 通常显示错误名称。应用自行定义的退出值应按程序说明解释。

| 错误码 | 数值 | 处理方法 |
| --- | --- | --- |
| `EPERM` | −1 | 不可终止 Shell。检查程序是否声明并持有输出设备。 |
| `ESRCH` | −2 | 用 `ps` 或 `appinfo` 检查目标是否存在。查询设备归属时表示设备空闲。 |
| `EINVAL` | −3 | 核对名称、参数个数、数值范围和命令格式。先查 `help 命令名`。 |
| `EBUSY` | −4 | 用 `ps` 和 `gpio` 查任务与设备，用 `appinfo` 查保留镜像。停止占用任务后再卸载或重试。 |
| `ENOSPC` | −5 | 用 `ps` 查任务槽，`slots` 查分区。大程序须释放分区 0 或采用独占加载。 |
| `ENOSYS` | −6 | 系统调用未实现。核对固件版本及配套头文件。 |
| `EIO` | −7 | 检查串口、文件及传输状态，按第 7.2 节处理。 |

### B.3 串口启动命令

在 PowerShell 中运行 `.\uart.cmd COM12` 或加 `attach` 连接。加 `check` 检查环境，加 `download` 下载系统。仅在引导程序显示 `READY` 且已有配套裸机镜像时，才用 `.\uart.cmd COM12 rider` 启动独立演示。

板上已在空提示符等待且串口未被占用时，执行 `.\uart.cmd COM12 load software/programs/fib.c` 可单次加载后断开。独占加载在 `load` 后加 `--full`。重新连接后按名称运行。
