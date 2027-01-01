# 串口引导与协作式多任务系统

**Live 版增加运行时装载。** 电脑将独立 C 文件编译为应用包。TinyOS 保留系统指令区，利用第二个写窗接收程序，再把应用作为一个协作式任务调度。系统共四槽，典型组合为 Shell、blink、swsort 和一个外部 app。[完整操作与限制](LiveC.md)及[TinyOS Live v1.5 实测](BoardResults.md#live-v15)单独列出。

**[TinyOS Live v1.5](Shell.md)** 保留四个任务槽和协作式调度。串口位流启用 RV32M 和 2 位动态分支预测。从关闭 M 扩展的旧版升级时，先[重建并配置位流](LiveC.md#deploy)，再下载 TinyOS。

配套终端在电脑上查找程序、编译并缓存对应分区的机器码，板端加载并创建任务。`ls` 列出可按名称运行的程序，`ls -l` 显示来源、状态和 PID，`ps` 查看正在运行的任务。可用 `prime 1000000 &` 加 `time matmul` 验证同一块 FPGA 上的两个计算任务。历次变更见 [CHANGELOG.md](CHANGELOG.md)。

> 以下主体保留[课程版 722fc71](https://github.com/sjy0630/risc-cpu/tree/722fc718b5426a69dfaee06edc43c91980b0ab5f)的设计与验收记录，配置和命令按当前 Live 版说明。

**课程设计规格 · 2026-12-23 · 基线 [d95afa4](https://github.com/sjy0630/risc-cpu/commit/d95afa4b677defccf7a3e2194b13f95a2ab6b99c)**

本次扩展由苏姜禹负责，使用 Codex 辅助开发。实现与实板验证见[运行记录](BoardResults.md)。[验收方案](SystemValidation.md)保留完整判据。

## 1. 演示目标

FPGA 配置完成后，CPU 先执行 Boot ROM 中的加载程序。电脑通过 UART 发送整份 TinyOS 镜像，Boot 校验后锁定指令写窗口，从地址 0 启动内核。此后串口用于提交命令和返回结果。可同时运行 Shell、LED 闪烁、拨码排序与后台素数统计，也可停掉前两个显示任务，改用 Rider 控制灯和数码管。更换镜像需复位回 Boot，无需重新综合硬件。

| 写报告时要回答的问题 | 对应文档 |
|---|---|
| 程序如何从电脑到达 CPU，下载失败怎么办？ | [引导与 UART](UartBoot.md)，含地址图、帧格式、时序、CRC 测试向量 |
| 一颗核怎样交替执行多个任务，寄存器保存在哪里？ | [内核设计](Kernel.md)，含栈布局、系统调用、调度、休眠与唤醒 |
| 何处要改 RTL，程序如何构建和装载？ | [接口增量](Interface.md#uart-boot-interface)、[程序构建](Programs.md#system-build)、[工程配置](Workflow.md#system-project) |
| 演示有哪些可复现的判据，如何区分估计和实测？ | [验证与报告](SystemValidation.md)、[时序记录](Timing.md#system-timing) |

### 系统组成

```mermaid
flowchart TD
    PC["电脑 · 交叉编译与串口终端"] <-->|"115200 8N1"| UART["UART 与收发 FIFO"]
    UART <-->|"数据端口 MMIO"| CPU["RV32IM + Zicsr 五级流水线"]
    ROM["Boot ROM · 复位入口"] -->|"下载阶段取指"| CPU
    CPU -->|"装载时经写窗口"| I["可写应用 IMEM"]
    I -->|"锁定后供内核和任务取指"| CPU
    CPU <-->|"栈、上下文、变量"| D["数据 RAM"]
    CPU <-->|"寄存器读写"| IO["开关、按键、LED、数码管"]
    CPU <-->|"ECALL / MRET"| CS["机器模式 CSR"]
```

CPU 在下载阶段和运行阶段复用同一条流水线。下载时，CPU 执行 Boot 软件并把串口数据写入两块存储器。运行时，CPU 执行内核与任务，UART 转为控制台。硬件负责同步收发、地址译码、写锁和异常跳转，软件负责解析协议、分配任务和切换上下文。

### 三套配置的界限

| 项目 | 默认求和 | 裸机排序 | 串口系统 |
|---|---|---|---|
| 程序来源 | [demo.S](../tests/asm/demo.S) 固定 ROM | [sort_demo.c](../tests/c/sort_demo.c) 双镜像 | Boot 固化，系统通过 RV02 下载，外部应用使用 AP03，整块加载兼容 AP02 和 AP01 |
| 复位入口 | 0 | 0 | `0x00010000`，成功后跳到 0 |
| 板级时钟 | 可用 100 MHz 直连 | 50 MHz MMCM | 50 MHz MMCM，周期 20 ns |
| 前递 / BPU / M / CSR | 1 / 0 / 0 / 0 | 1 / 0 / 0 / 0 | **1 / 2 / 1 / 1** |
| 外设写入 | LED 显示开关，SEG 显示高低字节和 | LED 显示开关，SEG 可排序 | blink 控制 LED，sort 控制 SEG，rider 同时占用两者。Shell 可写空闲 LED |
| 返回与复位 | 常驻循环 | 常驻循环 | 任务退出交还调度器，系统复位回 Boot |

[串口位流](../fpga/basys3_top.v)在综合时选择 64 项 BTB 和 2 位 BHT。`ENABLE_M=1` 控制整数乘除指令，M 态表示内核和任务运行的机器特权级。课程版串口系统也在 M 态运行，但使用静态预测并关闭了乘除法单元。比较性能时请核对位流、程序和计时范围。

## 2. 这次交付到哪里

系统阶段使用 S1–S6，以区别于原 CPU 的 M0–M4。各项描述完成条件，实际覆盖范围见[阶段记录](Development.md#system-progress)。

| 阶段 | 交付内容 | 最小可观察结果 |
|---|---|---|
| S1 | UART、FIFO、MMIO、时钟和引脚 | 轮询回显包含 `00` 与 `FF` 的字节流，错误位可清除 |
| S2 | Boot ROM、IMEM 写窗口、主机下载工具 | 坏包不启动，正确重传后运行，复位后同一位流可换程序 |
| S3 | 启动汇编、直接模式 mtvec、系统服务 | 应用通过 ECALL 获得返回值，MRET 回到调用后的指令 |
| S4 | 双任务切换 | 两个独立栈上的局部变量与返回 PC 可跨多次切换恢复 |
| S5 | 四槽轮转、休眠、串口阻塞、退出回收 | Shell 等待输入时 blink、sort、prime 仍前进，后台完成可唤醒 Shell |
| S6 | Shell、应用、性能测量 | 串口提交计算、返回结果、运行 Rider、查任务、停任务、基准、重启 |

S1–S2 可以用只写 LED 的微程序联调。S3–S5 可先将系统镜像预置到仿真存储器，从 PC 0 启动并启用与位流一致的 CSR、M 扩展和预测器，用测试输入代替 UART。两条路径汇合后再验证冷启动、软复位、错误恢复和板级时序。预置镜像的成功记录仅覆盖运行阶段。

**本次边界**：所有任务和内核均在 M-mode，共享地址空间。任务有独立栈，没有硬件权限隔离。调度依赖主动让出、阻塞或退出。`mcycle` 用于读时间，不会自行触发抢占。任务若长期占用 CPU，Shell 和休眠任务都会延迟，死循环可用 BTNC 恢复。定时器中断、抢占式时间片、U-mode、内存保护、文件系统及独立 ELF 装载均不计入本次交付。

## 3. 源文件与构建产物

下面列出实际文件。命令见[快速上板](BoardResults.md)和[程序指南](Programs.md)。

| 位置 | 职责及依赖 |
|---|---|
| `rtl/soc/` | 增加 UART RX/TX、FIFO、MMIO 寄存器、Boot ROM 与复位控制，在 `soc_top.v` 中接入取指和数据总线 |
| `fpga/` | 顶层穿透串口信号，配置 50 MHz、CSR、M 扩展、2 位动态预测、ROM 文件与约束，保留旧模式 |
| `software/boot/` | `boot_start.S`、`bootloader.c`、`boot.ld`，独立链接，轮询收包，不依赖系统调用 |
| [software/kernel](../software/kernel) | `start.S`、`trap.S` 和 `kernel.c` 负责启动、陷入、系统调用、轮转、等待与回收。`registry.c` 定义应用入口、参数和设备需求 |
| [设备访问](../software/kernel/kernel.c) | Boot 和内核直接访问 MMIO。应用通过系统调用写外设，Shell 的 `info` 额外只读 GPIO 快照 |
| [software/include](../software/include) | `abi.h` 定义共用编号及完成通知，`apps.h` 提供系统调用封装和基准结果定义 |
| [software/apps](../software/apps) | Shell、加载器、微基准和内置外设任务。`software/link.ld` 定义系统镜像 |
| [software/programs](../software/programs) | 电脑端全部[独立 C 示例](Programs.md#tinyos-live-v15-的独立应用)和链接脚本 `app.ld`。程序可通过 [tinyos.h](../software/include/tinyos.h) 输出。新增同目录源文件无需重建系统 |
| `scripts/` | 新增系统构建与下载入口，沿用已有 ELF 拆分规则。主机串口由一个进程独占 |
| `tb/soc/`、`tests/system/` | 模块级自检与需镜像、串口激励的集成测试分开，避免裸机回归误启动常驻系统 |

## 4. 串口命令与应用

### 4.1 控制台规则

收到二进制 ACK 后，主机转为终端。内核初始化完成后，Shell 打印 `TinyOS`、实际时钟、可用任务槽、调度方式和 `tinyos > ` 提示符。内置任务与系统一起构建。增强终端支持按名称启动，也可用 `load 路径` 分别保留最多三个应用，按名启动后用 `kill 名称` 停止、`unload 名称` 卸载。`apps`、`appinfo` 显示已装载的镜像名。

- 板端接收 255 个有效 ASCII 字节，另留一个零结尾。增强终端的短命令默认 63 字符，带参数的用户程序及加载路径上限 255。CR 或 LF 提交，连续 CRLF 合并。支持 BS 和 DEL 退格。
- 以空格或制表符分词。程序最多 12 个词，含 `argv[0]`，不含 `time`、`run` 或尾部独立的 `&`。不解析管道、重定向或带引号的程序参数。
- 只有 Shell 使用串口系统调用。输入为空或发送队列满时按[内核规则](Kernel.md)阻塞。发生帧错或溢出时清错误、废弃不完整行并提示重新输入。串口输出换行使用 CRLF。

| 命令 | 可观察行为和限制 |
|---|---|
| `help`、`info` | 列命令或报告实际 ISA 配置、时钟、内存、任务槽和协作式调度方式。`info` 同时回读 SW、BTN、LED、SEG |
| `ls`、`ls -l` | 增强终端按名称列出内置程序、电脑端程序和板上镜像。长列表显示 `NAME SOURCE STATUS PID`。普通串口助手可用 `apps` 查看板上程序。 |
| `ps` | 逐槽查询，显示 `PID NAME STATE RUNS YIELDS`。计数来自本次运行，空槽不显示 |
| `blink`、`swsort`（也支持 `run blink`、`run swsort`、`run sort`） | 从 PID 1–3 取最小可用号，打印 PID。重复启动同一类返回 `EBUSY`。PID 0 固定给 Shell |
| `rider` 或 `run rider` | 启动内置跑马灯。需要同时取得 LED 和 SEG，任一设备已被占用时返回 `EBUSY` |
| `prime [N] &`、`run prime [N]` | 后台统计上限 N 以内的素数，允许 0…1000000，默认 100000。先返回 PID，完成后打印结果和退出码 |
| `fib N` | N 为 0…47，按 F(0)=0、F(1)=1 迭代计算。例如 `fib 30` 返回 `832040` |
| `prime [N]` | 前台使用同一份程序和参数范围。`prime 1000` 返回 `168` |
| `sort 9 3 7 1` | 将四个 0…9 的十进制数升序排列，输出 `1 3 7 9`。直接计算，不占用数码管 |
| `matmul`、`matmul 1234 5678` | 两个参数各含四位十进制数字，按行给出两个 2×2 矩阵，省略时使用示例输入。输出两行 `19 22`、`43 50` 及周期数。另支持 `matmul N A B` 计算 N×N，以及 **`matmul M K N A B`** 计算矩形矩阵 A(M×K)·B(K×N)（各维 1–32）：A、B 各含对应元素个数，按行排列，可写连续数字（每位 0–9）或逗号分隔的带符号整数（如 `matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12`）。交互式输入用电脑端终端的 `mm` 命令（逐行提示，自动转换为上述单行命令） |
| `kill <pid>` | 十进制 PID，仅终止存在的后台任务。保护 Shell。释放设备，撤销等待，回收槽位 |
| `sw`、`led 0x1234` | 读取 16 位开关或写 LED。值须为 `0x` 加 1–4 位十六进制数，任何任务持有 LED 时拒绝手工写入 |
| `bench sort`、`bench syscall`、`bench switch`、`bench memory` | 空载时启动有限工作任务，Shell 主动让出等待，结束后打印结果。后台应用仍运行时返回 `EBUSY` |
| `reboot` | 发送结束消息并请求 SoC 软复位。回到 Boot 等待新帧，主机显式切换回下载模式 |

每个前台和后台程序都单独占一个任务槽。所有矩阵语法使用相同的[计算与计时函数](../software/programs/matmul.c)，使用 RV32M 的 `MUL` 和无符号加法，保留低 32 位，按有符号数显示。

- `Compute` 逐行通过 `CYCLE` 读取周期数并累加差值，包含计数系统调用的部分开销、元素索引、乘加和写入行缓冲。参数检查和逗号列表解析、结果格式化、UART 输出和行间让出在区间外。
- `time NAME …` 统计板上从执行命令到收到前台程序退出的周期数，包含创建任务、调度及输出，不含电脑编译、下载和串口最后几个字符的排空。

### 4.2 任务与设备的归属

**blink** 启动时写 `0xFFFF`，然后每次 `sleep(500)` 到期并获调度后切换 `0x0000` 与 `0xFFFF`。终止后清零 LED 并释放写权。500 ms 是期望的半周期，实际间隔包含轮询和调度延迟。

**swsort** 从原有 [C 排序程序](../tests/c/sort_demo.c) 提取四个半字节的冒泡排序。每轮读取开关和消抖后的按键，更新 SEG 后 `sleep(10)`。启动时显示原值，方向默认升序，初始化上键历史电平以免按住启动时误切换。`btn[0]` 上键的上升沿切换排序使能，`btn[1]` 下键保留。按电平判断 `btn[2]` 左键选升序、`btn[3]` 右键选降序，松开保持，左右同按右键优先。输入 `A372` 时，原值、升序、降序依次为 `A372`、`237A`、`A732`。只写 SEG，结束时清零 SEG。

**rider** 每轮休眠 10 ms。SW0 选择 6 轮或 20 轮步进一次，拨上时较快。SW1 加镜像，SW2 加拖尾，上键切换暂停。运行时 SEG 显示 CAFE，暂停时显示 16 位灯型。用 `info` 读回输出，用 `kill <pid>` 停止并清零两个设备。另行下载的[裸机 Rider](../tests/c/rider.c)独占整机，才使用单字符 `?` 和 `q`。

**prime** 采用奇数试除，使用 RV32M 的 `REMU`，每 16 次试除主动让出 CPU。应用通过 `WRITE` 输出结果，以 `EXIT` 提交退出码。后台程序完成后，Shell 恢复先前的输入。`kill <pid>` 可提前取消。

**bench** 复用一个任务入口和静态结果区。只允许 Shell 和一个基准任务参与。`bench sort` 测算法，不驱动 SEG。涉及调度的 switch 测试由 Shell 做搭档。完成后内核回收任务栈，Shell 从静态区读取结果并格式化。具体输入、轮次、计时边界与复现记录见[验收方案](SystemValidation.md)。

**在线应用** 通过 AP02 或 AP03 声明所需设备。`dice` 和 `wait` 默认在后台运行。`dice` 需同时取得 LED 和 SEG，申请失败不占用其中任何一项。`NOTIFY` 可向 Shell 发布点数，任务退出或被终止时释放设备。全部任务同处 M 态，只应运行遵守[设备访问约定](Kernel.md)的可信程序。

### 4.3 实板操作（历史记录）

前两项来自[自动验收日志](evidence/apps-session.txt)，第三项来自[手工复测](evidence/four-tasks.txt)。复现时以 `ps` 显示的实际编号为准。

1. **占满四槽。** 从仅有 Shell 开始，依次执行 `run blink`、`run sort`、`run prime 1000000`，立即 `ps` 可看到四行。本次 prime 为 PID 3，提前 `kill 3` 返回 OK，再次执行返回 ESRCH。用 `ps` 确认编号并停止 blink、sort。
2. **异步通知。** 执行 `run rider`、`run prime 30000`，在计算完成前键入 `fi` 并暂不按回车。本次板端输出 `[PID 2] prime 30000 exit 3245`，随后重画 `tinyos > fi`。补上 `b 30` 并回车，得到 `832040`。手动输入来不及时，可把上限增至 100000，预期个数为 9592。
3. **自然退出。** 手工复测确认上限为 100000 时返回 9592 并恢复输入。另一次在 blink 和 sort 运行时启动 `run prime 1000000`。先后执行两次 `ps` 和 `matmul`，等到后台通知 78498 后任务表由四行回到三行。详见[调度计数与结果分析](BoardResults.md#four-tasks)。

## 5. 报告用的系统调用示例

设 Shell 已因等输入而阻塞，blink 已点亮 LED。下图展示一次调度，省略普通计算指令。硬件只处理陷入、状态寄存和返回。选择哪个任务由软件决定。

```mermaid
sequenceDiagram
    participant A as blink
    participant H as CPU
    participant K as 内核
    participant B as sort
    A->>H: ECALL 请求 sleep 500 ms
    H->>K: 保存 mepc 和 mcause 并转入 mtvec
    K->>K: 保存 A 的帧与继续地址，登记唤醒时间
    K->>K: 选择 B，恢复 B 的帧与 mepc
    K->>H: MRET
    H->>B: 执行 B 的入口或继续地址
    B->>H: 更新数码管后请求 sleep 10 ms
    H->>K: 再次陷入
    K->>K: 无就绪任务时轮询串口和时间
```

写报告时可用这个例子说明三个容易混淆的动作。`sleep` 让当前任务暂时失去运行资格，`yield` 允许它下一轮立即再次获选，`exit` 释放其资源。三者都不会像裸机测试的 `EBREAK` 一样停止整颗 CPU。
