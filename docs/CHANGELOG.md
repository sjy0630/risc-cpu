# TinyOS 更新日志

本文件记录 TinyOS 串口操作系统的版本更新，版本号对应板端 `version` 命令的输出。TinyOS Live 沿用 RV02 Boot
协议。v1.5 的按名启动与手动分区加载均使用 AP03。`load --full` 支持 AP01 和 AP02。12 月 26 日的 v1.2 启用了硬件乘除和动态预测，升级时需更新位流。TinyOS Live 之前的课程版（RV01）作为前身一并列出。

历史版本的详细实现与实测依据见 [Shell.md](Shell.md)、[LiveC.md](LiveC.md)、[System.md](System.md)、
[BoardResults.md](BoardResults.md) 和 [UartBoot.md](UartBoot.md)。

## 版本一览

| 版本 | 时间 | 代码 | 摘要 |
| --- | --- | --- | --- |
| **v1.5** | 2026-12-27 | 基于 v1.4 | 统一分区加载、驻留保护、卸载和整块模式 |
| **v1.4** | 2026-12-26 | 基于 v1.3 | 电脑端应用目录、编译缓存、AP03 三分区、前后台独立任务和标准输出 |
| **v1.3** | 2026-12-26 | 基于 `e09dd9f` | 统一任务注册、设备、事件与矩阵计时，AP02 命名应用，四槽协作调度保持不变。 |
| **v1.2** | 2026-12-26 | `dd357dc` 及矩阵优化 | 串口位流启用 M 扩展与 BPU=2，矩阵改用硬件 MUL。[实板复测](BoardResults.md#live-v12) |
| v1.2 初版 | 2026-12-25 | `7efbab4` | `load 路径` + 路径补全、交互式 `mm`、任意维含负数 `matmul`、`exit`、Ctrl+C/U/L（Ctrl+L 清屏）、`help` 排版；沿用 RV02/AP01、不改位流 |
| **v1.1** | 2026-12-23 | `796df8a` | 电脑端行编辑/历史/补全/`top`；板端新增按名称管理任务、`time`、`appinfo`、`apps`、`gpio`、`uptime`、`version`、`restart`、`echo` 等；实板记录 CRC `2687DF4A` |
| **v1.0**（TinyOS Live 初版） | 2026-12-23 | `51f2e75`（合并 `f914030`） | 独立 4 KiB 应用区、AP01 在线加载、`load` / `run app`、数据快照与异步返回、主机工具与 5 个示例；实板记录 CRC `B62E68B0` |
| **课程版 TinyOS**（RV01，前身） | 2026-12-22 | `6a0a307`、`07eb0d5`、`722fc71` | UART 引导（RV01）、协作式四槽内核、Shell 与内置任务、Rider、后台 prime 与四任务实板验证；系统 CRC `83F713EB` |

> `version` 命令和 v1.x 命名始于 `796df8a`；之前的 Live 初版在本文档中回溯记为 v1.0。

## v1.5 · 分区加载与卸载（2026-12-27）

- `load 路径` 与按名运行共用分区分配逻辑。手动加载的镜像保留到卸载、整块替换或系统重启，最多保留三个。
- `unload NAME` 释放空闲镜像，运行中的程序须先停止。`load --full 路径` 供整块程序使用。
- 从 v1.4 升级需下载新固件、重连增强终端。四槽协作式调度及 FPGA 位流不变。见[验证记录](SystemValidation.md)。

## v1.4 · 程序与系统分离（2026-12-26）

- 增强终端的 `ls` 列出可运行的程序名，`ls -l` 显示来源、状态和 PID。普通串口助手可用 `apps` 查看板上程序。
- `fib`、`sort`、`matmul`、`prime` 和原 `software/live` 中的七个示例统一放入 [software/programs](../software/programs)，都可直接按名称运行。增强终端按名称查找，使用与板端空闲分区匹配的程序包。新程序可使用 `main(argc, argv)` 及 [tinyos.h](../software/include/tinyos.h) 的字符、整数和格式化输出。
- `blink`、`swsort`、`rider` 可直接按名称启动。源文件首行单独标注 `/* tinyos: background */` 的程序默认后台运行，例如 `dice` 和 `wait`。其他用户程序用 `NAME args` 前台执行，`NAME args &` 或 `run NAME args` 后台执行。两种方式均占一个 PID。`time NAME args` 测量前台运行，不含编译和上传。`run sort` 继续作为 `run swsort` 的别名。
- 保留四个 1 KiB 任务栈和协作式调度，最多三个不同的在线程序。AP03 按 2/1/1 KiB 分开链接代码、工作数据及快照。加载期间暂停其他在线任务，结束后恢复。旧格式可使用整个程序区。
- 仅更新软件，已有匹配的 RV32IM Live 位流可直接更新系统和电脑端工具。[验证记录](SystemValidation.md)区分仿真与历史板测。

## v1.3 · 任务与应用管理（2026-12-26）

- [注册表](../software/kernel/registry.c)保存入口、名称、参数、设备和任务标志。`WAIT_EVENT` 统一收输入、退出和消息，`GETC` 只读字节。`ACQUIRE`、`RELEASE` 和 `OWNER` 管理 LED 与 SEG。骰子通过 `NOTIFY` 交给 Shell 打印。
- [AP02](LiveC.md#protocol) 支持按名运行、停止和重启。首个完整指令字写入前失败可保留旧程序，覆盖后失败须重新加载。编译检查 880 B 栈预算，无法静态保证所有调用路径。
- 板端拆分 Shell，精简帮助，保留拼写提示。`run swsort` 取代拨码任务的旧名称，`run sort` 仍兼容。终端处理本地动作排队、程序名补全、矩阵压缩和 255 字符预判。
- 各种 `matmul` 输入共用逐行计时区间。`Compute` 计入访问和乘加，排除输出。`time matmul` 另报含输出与调度的 `Time`。
- [构建与回归记录](evidence/tinyos-v13-sim.txt)来自交叉编译和 RTL 仿真。保持 4 个任务槽、单外部应用区和协作调度，本版没有改 RTL，也没有新增实板数据。

## v1.2 · RV32IM 位流与矩阵优化（2026-12-26）

- `UART_BOOT` 下启用 RV32M 和 64 项 BTB + 2 位 BHT。Boot、系统及独立 Rider 使用 RV32IM + Zicsr，在线应用使用 RV32IM。固定裸机默认配置不变。旧位流须按[首次部署](LiveC.md#deploy)升级。
- 专用及通用矩阵乘法均直接相乘，按低 32 位累加。支持 `time matmul M K N A B` 的 7 个词和最长 255 字符输入。新增 `arithmetic.c` 实测整数乘除及取余。
- 55 项主机测试及两套串口验收通过。相同位流下，默认 2×2 的中位周期数由 783 降至 523。其他输入及计时口径见[对照记录](BoardResults.md#live-v12)。

## v1.2 初版（2026-12-25，历史配置）

### 新增

- **`load 路径` 命令**：在 `tinyos >` 提示符直接输入本地 `.c` 或 `.app` 路径并回车，电脑端在本机编译/封装，
  再按 AP01 流程上传；与旧版 `Ctrl+L` 上传走同一协议。输入时支持 **Tab 补全本地路径**（目录、`.c`、`.app`；
  连按两次列出候选，支持含空格的路径）；路径提示行支持 Backspace/Delete、左右键、Home/End、Ctrl+U、Ctrl+C。
- **`mm` 交互式矩阵乘法**（电脑端 `uart.cmd` 终端命令）：依次提示输入维数 `M K N`、矩阵 A 的 `M` 行（每行
  `K` 个整数）和矩阵 B 的 `K` 行（每行 `N` 个整数），支持空格/逗号分隔和负数；输入错误重试该行，`Ctrl+C`
  或空行取消。终端收集后自动向板子发送一行 `matmul M K N A B`，计算和结果输出由板端完成。
- **`matmul` 扩展**：
  - `matmul N A B`：N×N（N 为 1–32）；
  - `matmul M K N A B`：矩形 M×K 乘 K×N（各维 1–32，支持非方阵）；
  - A、B 按行排列，可写连续数字串（每位 0–9）或逗号分隔的带符号整数（**支持负数**，如
    `matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12`）；结果逐行输出并附 `Cycles:`；
  - 旧写法 `matmul`、`matmul 1234 5678` 保持不变。
- **`exit` 命令**：在 `tinyos >` 输入 `exit` 断开终端并回到 PowerShell，板上任务继续运行；支持 Tab 补全和
  `help exit`。Boot 的 `READY` 和 Rider 等非 Shell 状态仍用 `Ctrl+]` 退出终端。
- **Linux 风格按键**（电脑端终端与板端 Shell 均支持）：
  - `Ctrl+C`：中断当前输入行，回显 `^C` 并回到新提示符（在 `mm`/路径提示中取消本次输入）；
  - `Ctrl+U`：清除当前输入行并重画提示符；
  - `Ctrl+L`：清屏并重画提示符与当前输入行。

### 变更

- **`Ctrl+L` 改为清屏**，不再触发本地上传；上传改用 `load 路径`，或命令行
  `.\uart.cmd COM4 load 文件` / `scripts/download.py --load 文件`。板端 `No app` 提示改为 `use load <path>`。
- **`help` 排版**：每条命令单独一行，命令名与用法两列对齐，分类标题去掉行尾空格；`help <cmd>` 同样对齐，
  并列出同名命令的全部条目（如 `help prime` 同时显示前台 `prime` 与后台 `run prime`）。帮助中增补 `mm`、
  `exit` 和新版 `matmul` 语法；`help keys` 说明更新。
- **行长度**：板端 Shell 行缓冲由 64 字节扩为 256 字节；电脑端编辑器普通命令仍限 63 字符，`load ` 与
  `matmul ` 开头的命令行放宽到 255 字符（`mm` 收集的最终命令也必须 ≤255 字符）。
- **版本号**：板端 `version` 输出更新为 `TinyOS Live v1.2`。
- 电脑端终端：`AppKeys` 不再拦截 `Ctrl+L` 做上传；`upload()` 保留给 `load 路径`；连接提示和 `uart.cmd`
  提示更新。
- 文档与测试同步：`README.md`、`docs/Shell.md`、`docs/LiveC.md`、`docs/System.md`、`docs/BoardResults.md`；
  `tests/system/test_terminal.py`、`tests/system/test_load_app.py`、`tests/system/uart_system.cpp`；
  `scripts/check_live.py`、`scripts/check_board.py`。

### 说明与限制

- `Ctrl+C` 只中断**当前输入行**（或取消 `mm`/路径等本地交互），不会终止正在执行的板上前台命令；TinyOS 是
  协作式内核，不存在抢占式信号机制。后台任务停止用 `kill 名称/PID`。
- 在 `uart.cmd` 项目终端中 `Ctrl+C/U/L` 由电脑端编辑器处理；用普通串口工具直连板子时，板端 Shell 也实现了
  这三个按键（`Ctrl+L` 清屏依赖终端支持 ANSI 序列）。
- `mm` 生成逗号分隔的整数列表，最终命令受 255 字符限制。直接输入 `matmul` 时可使用连续数字缩短命令。若矩阵过大，终端会在发送前报错并取消。
- 矩阵元素按 32 位有符号整数计算（乘法用移位加法，避免 RV32I 触发 `__mulsi3`），旧实现的有符号累加可能溢出，
  现版已改用无符号累加；非法参数个数、元素个数或字符返回 `EINVAL`。
- 本版只改 `software/apps/shell.c` 等固件和电脑端脚本，不改 RTL/位流；板端新命令、按键和帮助文字需要重新
  编译 TinyOS 并经 UART 下载后生效，电脑端脚本改动立即生效。

### 初版升级步骤（仅适用于 `7efbab4` 及当时的旧位流）

```powershell
python scripts/build_system.py --system-only
# 在当前 TinyOS 提示符输入 reboot；看到 READY 后按 Ctrl+] 退出终端
.\uart.cmd COM4 download
```

重新编译后的镜像 CRC32 和字节数会变化，`docs/Shell.md` 的旧值（`2687DF4A`、`12,540 B` 等）对应 v1.1，
以新构建日志为准。2026-12-25 本地核对：`.text` 14,032 / 16,384 B，静态数据区结束于 `0x2bc0`
（上限 `0x2c00`，余量 64 B）；Shell 栈帧 400 B（任务栈 1 KiB）。

### 验证记录（2026-12-25 本地）

- `tests.system.test_terminal` 的 Editor/Session/Transcript/MatrixInput 共 **20 项通过**；
- `tests.system.test_load_app`、`tests.system.test_download` 共 **23 项通过（1 项原有跳过）**；
- 用 `riscv-none-elf-gcc` 按 `scripts/build_system.py` 同款参数编译完整 TinyOS 通过、无警告；
- 用同款 C 函数在 PC 端核对矩阵运算（3×3 连续数字、2×3×2 含负数、1×2×3、单位阵、非法元素个数等）结果正确。

### 涉及文件

- 板端：`software/apps/shell.c`
- 电脑端：`scripts/shell_terminal.py`、`scripts/download.py`、`scripts/check_live.py`、`scripts/check_board.py`、`uart.cmd`
- 文档：`README.md`、`docs/Shell.md`、`docs/LiveC.md`、`docs/System.md`、`docs/BoardResults.md`、`docs/CHANGELOG.md`
- 测试：`tests/system/test_terminal.py`、`tests/system/test_load_app.py`、`tests/system/uart_system.cpp`

## v1.1（2026-12-23，提交 `796df8a`）

基线为增强前的 TinyOS Live `08dc731`；沿用同一份 Basys3 位流、Boot ROM、RV02 协议、AP01 应用包和四槽
协作式调度。

### 新增

- **电脑端增强终端** `scripts/shell_terminal.py`：
  - 行编辑（方向键、Home/End、Backspace/Delete、Ctrl+W、Ctrl+U、Ctrl+C）、历史记录（↑/↓ 按前缀过滤）、
    Tab 补全命令/参数/`run` 候选、Ctrl+R 反向搜索；终端着色；`NO_COLOR` 关闭配色；
  - 本机命令 `clear`、`history`、`help keys`、`top`（约每秒 `ps` 刷新一次，`q`/Ctrl+C 退出）；
  - 空提示符下 `Ctrl+L` 上传本地 `.c`/`.app`，`Ctrl+]` 断开终端；`load` 与上传由本机编译入口配合。
- **板端 Shell**：
  - `help` 按分类列命令，新增 `help <cmd>` 上下文帮助；
  - `version`、`gpio`、`uptime`、`apps`、`appinfo`（应用代码/数据字节数与 CRC32）；
  - `time fib|prime|sort|matmul ...`：前台计时，按 50 MHz 换算微秒；
  - `restart PID|name`；`kill` 支持 PID 或名称（如 `kill blink`）；按名称管理任务、释放设备、恢复应用
    初始数据；
  - `echo TEXT` 原样回显；
  - 错误提示会给出拼写建议或操作建议（如 `matmull`、`prime 1000000`、设备被占用时的提示）。
- 配套实板记录与测试：`docs/Shell.md`、`docs/evidence/shell-v11-*.txt`、`tests/system/test_terminal.py`、
  `tests/system/uart_system.cpp` 扩充，`scripts/check_board.py`、`scripts/check_live.py` 更新。

### 变更

- 实板镜像：`version` 输出 `TinyOS Live v1.1`；RV02 下载帧 CRC32 `2687DF4A`。
- 指令区占用 12,540 / 16,384 B，系统静态数据（含对齐）2,824 / 3,072 B；四个任务栈与内核栈仍各 1 KiB。
- 普通命令行上限仍为 63 个 ASCII 字节；键盘编辑/历史/补全由电脑端终端实现，普通串口工具只能使用板端
  基础输入。
- 退出终端仍主要使用 `Ctrl+]`（v1.2 才改为 `exit` 命令，并保留 `Ctrl+]` 供 Boot/Rider 使用）。

### 验证记录

- [Shell.md](Shell.md) 记录：RV02 `2687DF4A` 首次 ACK；`time fib 30` 返回 832040、5,966 周期（119 µs）；
  `sum.c` 两次返回 55、`state.c` 两次返回 42；满槽/CRC 错误/接收超时后均可重新加载；最大 4,096 + 2,048 B
  代码数据通过。
- 主机端编辑器实板试验：后台 `prime 100000` 完成不影响草稿光标；`uptime` 跨过 32 位周期计数器回绕后
  仍正常；`kill blink`、`restart blink`、`led 0xAAAA` 等按名称任务管理通过。
- 引脚级仿真 342,536,428 周期、15,557 次陷入与返回配对，覆盖 CRC 错误、正常启动、任务管理与在线加载。

## v1.0（TinyOS Live 初版，2026-12-23，提交 `51f2e75`，合并 `f914030`）

在课程版（RV01）基础上增加运行时装载，实板版本 CRC32 `B62E68B0`；当时还没有 `version` 命令，文档在 v1.1
之后将其回溯称为 v1.0。

### 新增

- **独立 4 KiB 应用指令区**（`0x4000–0x4FFF`，通过 `0x10004000–0x10004FFF` 数据写窗写入），系统指令区扩展
  到 16 KiB；Boot ROM 同时兼容 RV01（8 KiB 指令）与 RV02（16 KiB 指令），两者均配 8 KiB 数据；应用区
  写/取指模式由 MMIO `0x40000024` 控制。
- **AP01 应用包与 `load` 命令**：16 字节小端头（`AP01`、代码字节数、初始数据字节数、CRC32）+ 代码 + 初始
  数据，最大 6,160 字节；Shell 收到 `load` 后打印 `APP READY`，接收校验成功后打印 `APP OK`。
- **`run app`**：内核以任务类型 APP 分配槽位和栈，从 `0x4000` 进入 `main`；启动时从 2 KiB 初始快照恢复
  数据和 BSS；`main` 返回值经异步通知由 Shell 打印。
- **主机侧工具与示例**：`scripts/compile_local.py`、`scripts/build_app.py`、`scripts/download.py`（AP01
  上传）、`scripts/check_live.py`；`software/live/` 下 5 个示例（`sum.c`、`state.c`、`switches.c`、
  `wait.c`、`triangular.c`）；[LiveC.md](LiveC.md) 操作说明、实板/仿真证据与资源时序记录。

### 继承自课程版的功能

- UART 115200 8N1、Boot 下载（RV01 协议兼容）、Shell（`help`、`info`、`ps`、`sw`、`led`、`kill`、`reboot`）、
  `run blink`/`run sort`/`run prime`/`run rider`、前台 `fib`/`prime`/`sort`/`matmul`、`bench` 等；退出
  终端使用 `Ctrl+]`。
- 实板记录：`sum.c` 两次运行返回 55；`state.c` 修改静态数据后两次返回 42；`wait.c` 主动让出后 `ps` 显示
  `YIELDS` 增长；系统镜像 RV02 CRC32 `B62E68B0`。

## 课程版 TinyOS（RV01，前身，2026-12-22，提交 `6a0a307` → `07eb0d5` → `722fc71`）

TinyOS Live 之前的基础版本，系统镜像 CRC32 `83F713EB`，是后续所有 v1.x 版本的功能基线。

### 主要内容

- **UART 引导与硬件**：Basys3 50 MHz（MMCM）、UART 115200 8N1、收发各 16 字节 FIFO、UART MMIO、
  Boot ROM（`0x10000`）、指令/数据分离的 IMEM/DMEM 与写锁；Boot 校验 RV01 帧后锁定指令写窗并从地址 0
  启动内核；下载失败可重传（`6a0a307`）。
- **协作式内核与 Shell**：四任务槽轮转、独立 1 KiB 栈、ECALL/MRET 陷入与系统调用、等待/休眠/唤醒、
  阻塞串口、退出回收；UART 控制台与基础命令（`6a0a307`）。
- **内置任务**：Shell、blink、sort、prime；Rider 可作独立裸机镜像（`07eb0d5`），也可在 TinyOS 中
  `run rider` 同时控制 LED 和数码管；`run prime` 后台统计素数并在完成时通过 UART 通知 Shell、恢复命令行
  （`722fc71`）。
- **前台计算与性能/验证**：`fib`、`prime`、`sort`、`matmul`、`bench`；外设归属冲突、满槽、提前取消、
  自然退出、四任务并行等实板记录与证据（`722fc71`）。
- **文档与验证**：[System.md](System.md)、[Kernel.md](Kernel.md)、[UartBoot.md](UartBoot.md)、
  [BoardResults.md](BoardResults.md) 等；实板命令、四任务与故障恢复记录保存在 `docs/evidence/`。

### 当时的限制

- 换程序需要整份镜像经 Boot 重新下载，不支持运行时加载独立 C 文件；
- 命令行仅 63 字符，无电脑端行编辑/历史/补全；退出终端只有 `Ctrl+]`；
- 没有 `version`、`appinfo`、`apps`、`time`、`restart`、`exit` 等 v1.1/v1.2 命令。
