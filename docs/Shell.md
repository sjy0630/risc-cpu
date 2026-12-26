# TinyOS Live v1.2 串口操作与上板验收

## 2026-12-26 实测记录（v1.2）

当前 [RV32IM 位流](Timing.md#timing-v12)已在 Basys3 上运行。启动时核对 `TinyOS Live v1.2` 和 `Basys3  RV32IM+Zicsr  50MHz  5-stage` 两行。RV02 CRC32 为 `6A8C88EF`，`info` 显示系统指令 13,996 B、静态数据 3,008 B。`version` 单独只显示软件版本，不能区分两次 v1.2 构建。

- `load software/live/arithmetic.c` 后执行 `run app`，板端返回 457122。`Ctrl+L` 用于清屏。
- `mm` 的维度输入 `2 3 2`，A 两行分别为 `1 -2 3` 和 `4 5 6`，B 三行分别为 `7 8`、`9 10`、`11 12`。结果为 `22 24` 和 `139 154`。
- 可直接输入 `time matmul 1 2 1 1,-2 3,4`，输出为 `-5`。`Cycles` 对通用版包含逐行结果输出，`Time` 还包括输出 `Cycles` 行的开销。[实板复测和周期对照](BoardResults.md#live-v12)记录了四组输入。

电脑负责键盘编辑、终端显示和编译 C，板上的 [Shell](../software/apps/shell.c) 解析命令、管理任务和输出计算结果。普通串口工具可以用板上命令，增强快捷键和 `top` 等本机功能需要用项目自带终端。版本变化见[更新日志](CHANGELOG.md)。

## 2026-12-23 实测记录（v1.1）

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

## 连接与升级

在仓库根目录操作，按实际端口替换 `COM12`。如果断电后尚未重新配置 FPGA，先按 [TinyOS Live 部署步骤](LiveC.md#deploy) 恢复配套位流。

| 板子当前状态 | 操作 |
| --- | --- |
| 已运行新版 TinyOS | 在 PowerShell 执行 `.\uart.cmd COM12`，按回车取得 `tinyos > ` 提示符，输入 `version` 确认版本。 |
| 使用未启用 M 扩展的旧位流 | 先按[完整部署](LiveC.md#deploy)构建 Boot、TinyOS 和位流并通过 JTAG 配置。 |
| 已配置 RV32IM 位流，仅更新系统软件 | 在 Ubuntu 或 WSL 执行 `python3 scripts/build_system.py --system-only`。回到旧 Shell 输入 `reboot`，看到 `READY` 后按 `Ctrl+]` 释放串口，按下一行下载。 |
| Boot 正在输出 `READY` | 确认已生成新版 `build/system/tinyos.elf`，在 PowerShell 执行 `.\uart.cmd COM12 download`。收到 ACK 后自动接入终端。 |

**`reboot` 会结束当前任务并清除已加载应用。** 如果只想关闭窗口，在 `tinyos >` 输入 `exit` 断开即可（Boot/Rider 状态仍可按 `Ctrl+]`）。用 `.\uart.cmd COM12 check` 可以检查 Python 和 pySerial，这一步不会打开串口。

## 键盘与本机命令

用英文输入法逐行操作。普通命令每行最多 63 个 ASCII 字符；`load PATH`（电脑端本地处理）、`matmul` 和 `time matmul` 可到 255 字符。粘贴多行时按提示符逐条提交。见到板上提示符后，电脑先在本地编辑，回车时才提交命令。`help keys` 可查快捷键。终端用颜色区分提示符、状态和错误。如需关闭配色，在 PowerShell 启动终端前执行 `$env:NO_COLOR='1'`，光标移动仍然可用。

> 退格、Tab 补全、方向键与历史都由电脑端终端 `scripts/shell_terminal.py` 实现，需用 `.\uart.cmd COMx`（或 `download.py --attach`）连接。普通串口助手直接连板子时，板端 Shell 只做最基础的字符输入：Tab 当空白、方向键会被判为非法字符，退格回显依赖该工具对 `\b` 的解释（显示成 `^H` 就是工具没有处理退格）。

| 按键或命令 | 作用 |
| --- | --- |
| ↑ / ↓ | 查历史。先输入 `run` 再按 ↑，只查以 `run` 开头的命令。按 ↓ 回到最新位置可恢复原来的草稿。 |
| ← / →、Home / End | 左右移动、跳到行首或行尾。Backspace 删除左边字符，Delete 删除光标处字符。 |
| Ctrl+W、Ctrl+U、Ctrl+C | 删除前一个词、清空当前行、取消当前输入。Ctrl+C 不会结束板上任务，停止后台任务用 `kill`。 |
| Tab | `ru` 后按一次补成 `run `，再输入 `pr` 并按一次补成 `run prime `。`run ` 后连按两次列出候选。`load ` 后按 Tab 补全本地路径（只补目录和 `.c`/`.app` 文件），连按两次列出候选。 |
| Ctrl+R | 输入片段后反向搜索，再按 Ctrl+R 找更早一条。第一次回车取回命令，第二次回车执行。Esc 或 Ctrl+C 取消搜索并恢复草稿。 |
| `history` | 列出当前终端会话最近 100 条非空命令，连续重复的命令只记一次。 |
| `mm` | 交互式矩阵乘法：先输入三个维数 `M K N`，再逐行输入矩阵 A（M 行，每行 K 个整数）和 B（K 行，每行 N 个整数）；整数可带负号，空格或逗号分隔。终端在本地收集输入后自动发送一行 `matmul M K N A B` 给板子计算并显示结果。 |
| `clear`、`top` | 清屏、约每秒向板子查询一次 `ps`。按 `q` 或 Ctrl+C 退出刷新。 |
| Ctrl+L | 清屏（清空终端并重画提示符和当前输入行）。上传本地文件请用 `load 路径` 或 `.\uart.cmd COM4 load 文件`。 |
| `exit` | 断开终端并回到 PowerShell；板上任务继续运行。Boot/Rider 状态仍可用 `Ctrl+]`。 |

## 上板验收

以下是操作步骤与**预期现象**。开始前运行 `ps`，从只有 `shell` 的状态开始。若已有 `blink` 或 `sort`，跳过相应的启动命令。PID 由板子分配，以当次 `ps` 为准。

### 1. 看帮助，试一次输错命令

逐条执行 `help`、`help prime`、`info`、`uptime`。`help` 现在按分类、每条命令单独一行列出，命令名与用法两列对齐；`help prime` 同样对齐显示素数统计的两种用法。还会看到系统与设备信息，以及本次 Shell 启动以来的整秒数。再试下面三条。

| 输入 | 预期 |
| --- | --- |
| `matmull` | 给出拼写建议 `matmul`，由用户确认后再执行。 |
| `prime 1000000` | 提示改用 `run prime 1000000`。前台上限为 10,000，后台上限为 1,000,000。 |
| `echo hello TinyOS` | 板子回传 `hello TinyOS`。 |

### 2. 观察外设归属，按名称重启任务

逐条输入 `run blink`、`run sort`、`ps`、`gpio`。任务表应显示 `3/4 used`。LED 闪烁，数码管显示拨码或排序结果，`gpio` 应显示开关、按钮、LED、数码管的读数及输出设备归属。

1. 输入 `led 0xAAAA`，应收到 `EBUSY` 和占用 LED 的任务信息。
2. 输入 `kill blink`，再按 Ctrl+R，输入 `AAAA`，按一次回车取回 `led 0xAAAA`，确认后再按回车。LED 应交错点亮，拨码排序仍可用。
3. 输入 `run blink`，再输入 `restart blink`，用 `ps` 确认只有一个 blink。两条管理命令 `kill` 和 `restart` 都支持名称或 PID。重启只适用于仍在运行的后台任务，PID 可能改变。重启 prime 沿用原上限，重启 app 会恢复应用初始数据。

### 3. 四任务与异步回显

输入 `run prime 1000000`，再输入 `top`。素数统计完成前应能看到四个任务。比较两次刷新时的 `RUNS` 和 `YIELDS`，前者统计任务恢复运行次数，后者统计主动让出次数。查询本身也会让 Shell 运行，不能用计数比例推算 CPU 占用率。

按 `q` 退出刷新。输入 `fib 30`，按一次 ← 把光标移到 `3` 和 `0` 中间，**先别按回车**。当板子打印 `[PID n] prime 1000000 = 78498` 时，终端应恢复整行和光标。按 End、回车，结果应为 `832040`。再次 `ps`，应回到三个任务。

### 4. 给前台计算计时

输入 `time fib 30`，检查结果 `832040` 及周期数、微秒数。也可以试 `time matmul`、`time sort 9 3 7 1` 和 `time prime 1000`。50 MHz 下 50 个周期为 1 微秒。`time` 统计板上执行命令经过的周期，包含期间的任务调度和结果输出开销。做算法性能对照时应单独标明计时区间，详见 [基准测试说明](SystemValidation.md)。

### 5. 上传一个 C 程序

在空提示符下输入 `load software/live/sum.c` 并回车（路径可用 Tab 补全）。预编译好的 `build/sum.app` 同样可用。看到 `APP OK` 后依次输入 `apps`、`appinfo`、`run app`。检查内置任务与已加载应用、指令和初始数据字节数及 CRC32，最后应收到 `[PID n] app = 55`。再次运行 `run app` 可复算，blink 和 sort 保持运行。

`run app` 提示缺少镜像时先上传。若四个槽都在用，输入 `ps`，等有限任务结束或用 `kill` 释放一个后台槽。上传期间请勿另开串口工具。应用格式、编译依赖和失败恢复见 [LiveC.md](LiveC.md)。该文档中的原版镜像大小、CRC 和验收日志保留作历史记录。
