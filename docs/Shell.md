# TinyOS Live v1.5 串口操作与上板验收

[项目终端](../scripts/shell_terminal.py)在电脑上查找、交叉编译并上传程序。板上 [Shell](../software/apps/shell.c) 解析参数、启动任务并处理输出。所有独立 C 程序统一放在 [software/programs](../software/programs)，由 FPGA 上的 RISC-V CPU 执行。`blink`、`swsort`、`rider` 和 `bench` 随系统镜像提供。版本变化见[更新日志](CHANGELOG.md)。

**PID 0 常驻 Shell，另有三个任务槽。** 前台程序和后台任务各占一个槽。单核 CPU 采用协作式轮转调度，长循环应定期调用 `yield()` 或休眠，否则 Shell 也无法执行 `kill`。每个任务有独立的栈，程序共享 M 态地址空间，只运行可信代码。

## 连接与升级

在仓库根目录操作，按实际端口替换 `COM12`。如果断电后尚未重新配置 FPGA，先按 [TinyOS Live 部署步骤](LiveC.md#deploy) 恢复配套位流。

终端需要 Python 3.9 或更新版本和 pySerial。编译 C 还需要支持 RV32IM/ILP32 的裸机 RISC-V GCC，例如 `riscv64-unknown-elf-gcc`。可把编译器加入 PATH，或用 `RISCV_GCC` 指定可执行文件。Windows 上未找到本机编译器时，终端可调用 WSL 中的 Python 3 和交叉编译器。只上传已经打包的 `.app` 时无需编译器。

| 板子当前状态 | 操作 |
| --- | --- |
| 已运行新版 TinyOS | 在 PowerShell 执行 `.\uart.cmd COM12`，按回车取得 `tinyos > ` 提示符，执行 `version` 检查是否为 `TinyOS Live v1.5`。 |
| 使用未启用 M 扩展的旧位流 | 先按[完整部署](LiveC.md#deploy)构建 Boot、TinyOS 和位流并通过 JTAG 配置。 |
| 已配置 RV32IM 位流，仅更新系统软件 | 在 Ubuntu 或 WSL 执行 `python3 scripts/build_system.py --system-only`。回到旧 Shell 输入 `reboot`，看到 `READY` 后按 `Ctrl+]` 释放串口，按下一行下载。 |
| Boot 正在输出 `READY` | 确认已生成新版 `build/system/tinyos.elf`，在 PowerShell 执行 `.\uart.cmd COM12 download`。收到 ACK 后自动接入终端。 |

**`reboot` 会结束当前任务并清除已加载应用。** 如果只想关闭窗口，在 `tinyos >` 输入 `exit` 断开即可（Boot/Rider 状态仍可按 `Ctrl+]`）。用 `.\uart.cmd COM12 check` 可以检查 Python 和 pySerial，这一步不会打开串口。

## 查看和启动程序

在增强终端的 `tinyos >` 提示符下输入 `ls`。终端合并内置程序、电脑目录里的程序和板上已装入的独立镜像，按名称排序，同名只列一次。列表只包含程序名，`help`、`ps` 等命令和链接脚本 `app.ld` 不在其中。查看[全部示例的参数和预期结果](Programs.md#tinyos-live-v15-的独立应用)。

输入 `ls -l` 查看四列详情。`help ls` 可随时查看简明用法。

| 列 | 含义 |
| --- | --- |
| `NAME` | 启动时输入的名字，省略 `.c` 后缀。 |
| `SOURCE` | `builtin` 随系统提供，`PC` 在电脑上有源文件，`board` 仅在板上有已装入的镜像。 |
| `STATUS` | `available` 可按名启动，`loaded` 已装入且空闲，`running` 正在运行。正在运行时优先显示 `running`。 |
| `PID` | 运行中的任务号，可交给 `kill` 或 `restart`。 |

例如，输入 `sum 10` 后再用 `ls -l` 查看。若板上仍保留刚运行的镜像，`sum` 的来源是 `PC`，状态为 `loaded`。状态只表明板上有同名镜像，源码可能已经改过。普通启动会重新检查源码。若旧镜像由 `load` 保留，须先用 `unload sum` 卸载。任务槽、程序分区或外设被占用时，列表里的程序仍可能暂时无法启动。

`load 路径` 会保留一个分区。`unload NAME` 释放已停止的镜像。整块加载使用 `load --full 路径`，会替换全部闲置应用。详见[分区与卸载](LiveC.md#手动装载演示)。

`apps` 分开列出电脑目录和板端信息，`appinfo` 查看板上镜像的大小、CRC32 和运行状态，`ps` 只显示已占用的任务槽。使用普通串口助手时可用 `apps` 查看板上程序，`ls` 和 `ls -l` 需要增强终端。

| 命令 | 执行方式 |
| --- | --- |
| `blink`、`swsort`、`rider` | 直接启动内置后台任务，等效于 `run 名称`。`run sort` 兼容旧版拨码排序命令。 |
| `bench sort` | 内置基准测试，先停掉其他后台任务。 |
| `sum`、`fib`、`prime`、`sort`、`arithmetic`、`matmul` | 单独输入名称后按提示填写参数。空行或 Ctrl+C 取消。可直接输入 `sum 10` 或 `sort 12 -3 7`，分别得到 `55` 和 `-3 7 12`。 |
| `dice`、`wait` | 这两个常驻示例默认后台运行。用 `kill dice` 或 `kill wait` 停止，不支持 `time`。 |
| `prime 100000` | 前台执行。Shell 等待程序结束，其他任务仍可运行。 |
| `prime 1000000 &` 或 `run prime 1000000` | 后台执行。Shell 返回 PID，可以继续输入命令。用空格隔开末尾的 `&`。 |
| `time fib 30` | 前台执行并显示板端总周期和微秒数，包含调度与输出，不含电脑编译和上传。 |
| `kill prime`、`restart prime` | 停止或重启正在运行的任务。也可指定 PID。重启使用已装入的镜像和原参数。 |

把自己的 `NAME.c` 放入 `software/programs` 即可按名字运行。默认前台执行。若要让常驻程序默认在后台运行，将 `/* tinyos: background */` 单独写在源文件第一行，见 [wait.c](../software/programs/wait.c)。

也可在启动终端前设置 `TINYOS_PROGRAMS`，例如 PowerShell 中的 `$env:TINYOS_PROGRAMS='D:\tinyos\myapps'`。多个目录在 Windows 用分号、在 Linux 用冒号分隔。终端依次搜索这些目录，最后搜索仓库自带目录，同名时用先找到的文件。每次提交命令或用 Tab 补全时重新查找，无需重启终端。

程序名须符合 `[a-z][a-z0-9_]{0,12}`，不能与系统及终端命令重名。入口可用 `int main(int argc, char **argv)`，含程序名最多 12 个参数。板端按空格和制表符分词。C 接口见 [tinyos.h](../software/include/tinyos.h)，示例及编译细节见[在线应用说明](LiveC.md)。

### 多个程序怎样共存

每个运行中的 AP03 程序占用一块独立的代码区和数据区。内核保存每个任务的执行现场。程序退出后，空闲区可装入其他程序。一个程序名同一时间只能运行一个实例。

| 分区编号 | 代码上限 | 静态数据上限 | `slots` 对应位 |
| --- | --- | --- | --- |
| 0 | 2048 B | 1024 B | bit 0 |
| 1 | 1024 B | 512 B | bit 1 |
| 2 | 1024 B | 512 B | bit 2 |

按名称启动时，终端先用 `slots NAME` 查询板上状态。若同名程序由 `load` 保留，直接运行该镜像。其余情况优先重用同名程序的分区，其次选空分区，最后才替换其他已停止的自动加载程序。同等条件下先选小分区 2、1，空间不足时尝试分区 0。终端按目标地址链接，缓存编译结果并上传 AP03 包。上传期间，内核只暂停调度动态加载的应用，内置任务仍可运行。上传结束后恢复调度。

`slots` 的结果是位图。`SLOTS 7` 表示三个分区都可用，`SLOTS 0` 表示没有空闲任务槽或没有可写分区。遇到 `ENOSPC` 时，用 `ps` 查看任务槽，用 `appinfo` 检查分区。`kill NAME` 结束任务，`unload NAME` 释放已停止的镜像。手动加载只需可写分区，启动时才需要空闲任务槽。

## 键盘与本机命令

用英文输入法逐行操作。终端编辑器的普通命令上限为 63 个 ASCII 字符，`load PATH`、`run`、`time` 和用户程序命令行可到 255 字符。回车提交后，粘贴的后续命令会等待板端提示符，`mm`、`load`、`exit` 也按顺序处理。上传失败时终端会提示并清除已排队的输入，避免后续 `run app` 误启动旧镜像。

`help keys` 可查快捷键。终端用颜色区分提示符、状态和错误。如需关闭配色，在 PowerShell 启动终端前执行 `$env:NO_COLOR='1'`，光标移动仍然可用。

> 普通串口助手（115200 8N1）可使用板端 `help`、任务管理、外设命令及已装入的程序。它不会自动查找电脑上的源码。Tab 会被当作空白，方向键的转义序列会被判为非法字符。`load PATH` 需要项目终端读取电脑文件，板端单独的 `load` 会进入二进制接收状态。

| 按键或命令 | 作用 |
| --- | --- |
| ↑ / ↓ | 查历史。先输入 `run` 再按 ↑，只查以 `run` 开头的命令。按 ↓ 回到最新位置可恢复原来的草稿。 |
| ← / →、Home / End | 左右移动、跳到行首或行尾。Backspace 删除左边字符，Delete 删除光标处字符。 |
| Ctrl+W、Ctrl+U、Ctrl+C | 删除前一个词、清空当前行、取消当前输入。Ctrl+C 不会结束板上任务，停止后台任务用 `kill`。 |
| Tab | `ru` 后按一次补成 `run `，再输入 `pr` 并按一次补成 `run prime `。`run ` 后连按两次列出候选。`load ` 后按 Tab 补全本地路径（只补目录和 `.c`/`.app` 文件），连按两次列出候选。 |
| Ctrl+R | 输入片段后反向搜索，再按 Ctrl+R 找更早一条。第一次回车取回命令，第二次回车执行。Esc 或 Ctrl+C 取消搜索并恢复草稿。 |
| `history` | 列出当前终端会话最近 100 条非空命令，连续重复的命令只记一次。 |
| `mm` | 输入三个维数 `M K N`（各为 1 到 32），再逐行输入 A（M 行，每行 K 个整数）和 B（K 行，每行 N 个整数）。用空格或逗号分隔带符号的 32 位整数。空行或 Ctrl+C 取消。 |
| `clear`、`top` | 清屏、约每秒向板子查询一次 `ps`。按 `q` 或 Ctrl+C 退出刷新。 |
| Ctrl+L | 清屏（清空终端并重画提示符和当前输入行）。上传本地文件请用 `load 路径` 或 `.\uart.cmd COM4 load 文件`。 |
| `exit` | 断开终端并回到 PowerShell，板上任务继续运行。Boot/Rider 状态仍可用 `Ctrl+]`。 |

`mm` 将两组矩阵打包成一行 `matmul M K N A B`。每个矩阵单独选格式，元素都在 0 到 9 时连写数字，其余情况用逗号分隔。终端在输入维数和每一行后检查最短可能长度，超过 255 字符会提前提示。两张 8×8 全 1 矩阵可压缩为 142 个字符。`16 8 16` 至少需要 256 个元素，单是数字就已超限。

## 上板验收

以下为 v1.5 的操作步骤与预期现象。分区加载见[实板记录](evidence/tinyos-v15-load.txt)。开始前运行 `ps`，从只有 `shell` 的状态开始。PID 由板子分配，以当次 `ps` 为准。旧版实测记录保留在文末。

### 1. 观察两个在线程序与外设任务并发

先输入 `ls`、`ls -l`，确认程序列表中有内置的 `blink` 和电脑端的 `prime`、`matmul`、`dice`。再依次执行下面的命令，可一次粘贴多行。

```text
blink
ls -l
prime 1000000 &
time matmul 1234 5678
appinfo
ps
```

`ls -l` 应显示 `blink` 的状态为 `running` 并列出 PID。LED 应继续闪烁。若 `prime` 仍在运行，`matmul` 执行时 Shell、blink、prime、matmul 会占满四个槽。前台矩阵乘法应打印 `19 22`、`43 50` 两行及周期数。等 Shell 能接收 `ps` 时，前台任务已退出，可以用 `appinfo` 查看两个程序分别装入的分区。素数统计完成后应收到带 PID 的结果 `78498` 以及退出状态 0。等它结束后继续下一步。

### 2. 观察外设归属，按名称重启任务

保持 blink 运行。逐条输入 `swsort`、`ps`、`gpio`。任务表应显示 `3/4 used`。LED 闪烁，数码管显示拨码或排序结果，`gpio` 应显示开关、按钮、LED、数码管的读数及输出设备归属。`run sort`、`kill sort`、`restart sort` 兼容拨码排序的旧名，任务表统一显示 `swsort`。带数字参数的 `sort 9 3 7 1` 会从电脑装入排序程序，预期输出 `1 3 7 9`。

1. 输入 `led 0xAAAA`，应收到 `EBUSY` 和占用 LED 的任务信息。
2. 输入 `kill blink`，再按 Ctrl+R，输入 `AAAA`，按一次回车取回 `led 0xAAAA`，确认后再按回车。LED 应交错点亮，拨码排序仍可用。
3. 输入 `run blink`，再输入 `restart blink`，用 `ps` 确认只有一个 blink。两条管理命令 `kill` 和 `restart` 都支持名称或 PID。重启只适用于仍在运行的后台任务，PID 可能改变。重启 prime 沿用原上限，重启 app 会恢复应用初始数据。

### 3. 四任务与异步回显

输入 `run prime 1000000`，再输入 `top`。素数统计完成前应能看到四个任务。比较两次刷新时的 `RUNS` 和 `YIELDS`，前者统计任务恢复运行次数，后者统计主动让出次数。查询本身也会让 Shell 运行，不能用计数比例推算 CPU 占用率。

按 `q` 退出刷新。输入 `fib 30`，按一次 ← 把光标移到 `3` 和 `0` 中间，**先别按回车**。当板子打印 `[PID n] prime: 78498` 和 `[PID n] prime exit 0` 时，终端应恢复整行和光标。按 End、回车，结果应为 `832040`。再次 `ps`，应回到三个任务。若此时 `prime` 还在运行，需先等它结束或用 `kill prime` 腾出任务槽。

### 4. 给前台计算计时

输入 `time fib 30`，检查结果 `832040` 及周期数、微秒数。也可以试 `time sort 9 3 7 1` 和 `time prime 1000`。50 MHz 下 50 个周期为 1 微秒。

对照 `time matmul 2 2 2 1234 5678`、`time matmul 1234 5678` 和 `time matmul 2 1234 5678`，结果都应为两行 `19 22`、`43 50`。`Compute: ... cycles` 累加每行取数和乘加的周期，不计结果格式化与串口输出。外层 `Time ... cycles (... us)` 统计板端命令执行总耗时，含期间的调度、结果和 `Compute` 行输出，不含 `Time` 行自身。详见[基准测试说明](SystemValidation.md)。

### 5. 手动加载与旧程序兼容

在空提示符下输入 `load software/programs/sum.c`。看到 `APP OK` 后执行 `appinfo`，应显示 `name=sum` 和 `keep`。输入 `sum`，按提示输入 `10`，应输出 `55`。用 `sum 100` 再次运行，结果为 `5050`。执行 `unload sum` 释放镜像。

若要手动上传预编译的分区程序，可先执行 `python3 scripts/build_app.py software/programs/fib.c --slot 1 --out build/fib.app`，然后在项目终端执行 `load build/fib.app` 和 `fib 30`。AP01 和 AP02 包使用 `load --full 路径`，该命令会替换所有闲置的在线镜像。详见[用户手册第 6 章](UserManual.md#guide-06)。

上传期间请勿另开串口工具。传输失败时先看 `appinfo`。新程序首个完整指令字写入前，旧程序仍可执行。开始覆盖后若超时或 CRC 错误，需重新上传目标镜像。详见[应用格式和恢复步骤](LiveC.md)。

### 6. 验证骰子应用的设备互斥

1. 保持 blink 和 swsort 运行，输入 `dice`。启动应返回 `EBUSY`，此时 `gpio` 仍显示 LED 和 SEG 分别归 blink 和 swsort。
2. 执行 `kill blink`，再次输入 `dice` 仍应返回 `EBUSY`。执行 `led 0xAAAA` 应成功，证明启动失败没有占走空闲的 LED。
3. 执行 `kill swsort`、`dice`、`gpio`，检查两项输出均归 dice。按一下方向键，数码管显示 1 到 6 的点数，亮灯数量与点数相同，Shell 应显示相应的 `[PID n] dice: 点数` 消息。
4. 执行 `kill dice` 和 `gpio`，检查两项输出清零且设备释放。重新执行 `run blink`、`run swsort` 应成功。

## 历史实测 · 2026-12-26（v1.2）

当时的 [RV32IM 位流](Timing.md#timing-v12)已在 Basys3 上运行。启动时核对 `TinyOS Live v1.2` 和 `Basys3  RV32IM+Zicsr  50MHz  5-stage` 两行。RV02 CRC32 为 `6A8C88EF`，`info` 显示系统指令 13,996 B、静态数据 3,008 B。`version` 单独只显示软件版本，不能区分两次 v1.2 构建。

- 当时使用旧路径 `load software/live/arithmetic.c` 后执行 `run app`，板端返回 457122。`Ctrl+L` 用于清屏。
- `mm` 的维度输入 `2 3 2`，A 两行分别为 `1 -2 3` 和 `4 5 6`，B 三行分别为 `7 8`、`9 10`、`11 12`。结果为 `22 24` 和 `139 154`。
- 可直接输入 `time matmul 1 2 1 1,-2 3,4`，输出为 `-5`。`Cycles` 对通用版包含逐行结果输出，`Time` 还包括输出 `Cycles` 行的开销。[实板复测和周期对照](BoardResults.md#live-v12)记录了四组输入。

## 历史实测 · 2026-12-23（v1.1）

Basys3 沿用原位流。新版 RV02 下载帧 CRC32 为 `2687DF4A`。指令占 12,540 / 16,384 B，系统静态数据含对齐占 2,824 / 3,072 B。四个任务栈与内核栈仍各为 1 KiB。上述数据是软件镜像占用，硬件资源与时序仍见 [TinyOS Live 实现报告](Timing.md#live-timing)。

| 验证 | 观测结果 |
| --- | --- |
| [UART 引脚仿真](evidence/shell-v11-sim.txt) | 342,536,428 周期，15,557 次陷入与返回配对，覆盖 CRC 错误、正常启动、任务管理与应用加载。 |
| [实板命令与外设](evidence/shell-v11-board.txt) | 合法镜像首次 ACK。错误提示指出 LED 被 blink 占用，按名称重启与停止均成功。一次 `time fib 30` 返回 832040，耗时 5,966 周期，取整为 119 微秒。 |
| [实板在线加载](evidence/shell-v11-live.txt) | `sum.c` 两次返回 55，`state.c` 两次返回 42。满槽时新任务被拒绝，CRC 错误和接收超时后均可重新加载。最大代码及数据长度 4,096 + 2,048 B 通过。 |

另用电脑端编辑器连接实板，向编辑器输入按键序列。两次 `top` 刷新间 PID 3 的 `YIELDS` 从 775 增至 18,530。后台 `prime 100000` 回传 9,592 后，`fib 30` 的草稿与数字之间的光标位置保留，提交得到 832,040。实板 `uptime` 先后读到 78 和 90 秒，运行时间超过了 50 MHz 下 32 位周期计数器的约 85.9 秒回绕间隔。

### 手动操作记录

在 Windows 终端上，`he` 和 `pr` 分别按 Tab 补成 `help prime` 的两个词。`run ` 后两次 Tab 列出候选，Ctrl+U 清行后按 ↑ 可以调回历史。另一次手动试验运行 `run prime 300000`，用 `top` 看到四个任务。退出刷新后，在 `time fib 30` 的两个数字之间等待通知，随后退格并重新输入 `3`。命令正常返回 832,040 和计时，确认后台输出没有改变编辑位置。

最后用 `kill blink` 释放 LED，按 Ctrl+R 检索 `AAAA`，取回并执行 `led 0xAAAA`，确认 LED 交错点亮。运行 `run blink` 和 `restart blink` 后 LED 恢复闪烁。预先加载的 `sum.c` 通过 `run app` 再次返回 55。
