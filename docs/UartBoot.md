# UART 下载与 Bootloader 设计规格

**先识别提示符，再发送镜像。** TinyOS Live v1.5 沿用同一组串口，Boot 和运行中的系统分别接收两类镜像。

| 板端提示 | 主机操作 | 传输内容 | 成功后的状态 |
| --- | --- | --- | --- |
| `READY` | `.\uart.cmd COM12 download` | RV02 系统帧。Boot 也兼容 RV01 | 单字节 ACK 后从地址 0 开始运行 |
| `tinyos >` | `load software/programs/sum.c` | 查询 `slots sum`，按分区编译并发送 `load N sum keep` | 板端检查运行状态，空闲时回复 `APP READY` |
| `tinyos >` | `fib 30` 等程序命令 | 查询 `slots fib`。若已有手动保留的同名镜像，直接执行，否则编译后发送 `load N NAME` | 空闲时板端回复 `APP READY` |
| `APP READY` | 增强终端自动发包 | 分区用 AP03，整块用 AP02 或 AP01 | `APP OK` 后按名执行，手动上传只安装 |

RV 帧的 CRC32 位于帧末尾，覆盖帧头和负载。AP 包的 CRC32 位于偏移 12，覆盖偏移 16 至包尾，包括 AP02 和 AP03 的元数据。详见[部署步骤](LiveC.md#deploy)和[布局](LiveC.md#protocol)。

> 课程版 [722fc71](https://github.com/sjy0630/risc-cpu/tree/722fc718b5426a69dfaee06edc43c91980b0ab5f) 使用 RV01。本文同时保留 RV01 校验向量和旧版验收记录。

[系统总览](System.md) · [内核与任务](Kernel.md) · [验证与验收](SystemValidation.md)

本文对应[串口硬件](../rtl/soc/uart_mmio.v)、[Boot 固件](../software/boot/bootloader.c)与[主机工具](../scripts/download.py)。板端实测与仿真覆盖见[复现记录](BoardResults.md)。

## 1. 启动路径

Basys3 使用 [basys3_top](../fpga/basys3_top.v) 将板载 100 MHz 分频到 50 MHz。CPU、存储器和 UART 共用这一路时钟。[串口构建脚本](../fpga/scripts/build_uart.tcl) 通过 `UART_BOOT` 选择 `ENABLE_CSR=1`、`ENABLE_M=1`、`BPU_MODE=2`、`ENABLE_FORWARDING=1`。Boot、TinyOS 和独立 Rider 均按 RV32IM + Zicsr、ILP32 编译，禁用压缩指令。

位流包含硬件、Boot 指令和 Boot 常量。从关闭 M 扩展的旧位流升级时，先[重建并通过 JTAG 配置 FPGA](LiveC.md#deploy)，再通过 UART 下载系统。原有硬件和 Boot 已与当前源码一致时，更新内核、Shell 或内置任务只需重新编译并下载系统镜像。单独更换在线 C 应用可直接在 Shell 下完成，无需复位。

[Vivado 建工程脚本](../fpga/scripts/create_project.tcl) 支持 `use_uart_boot`，默认关闭。打开时要求同时设置 `use_basys3_50mhz=1`、`use_custom_program=0`，参数冲突或 Boot 镜像缺失时终止建工程。以下地址保护和启动限制仅在 UART 模式生效。原有仿真和固定程序仍可访问低半区数据 RAM，保持已有汇编用例可复现。

```mermaid
flowchart TD
    A["SoC 复位，打开写窗口"] --> B["Boot 初始化，发送 READY"]
    B --> C["校验帧头，接收并写入两段镜像"]
    C --> D{"收齐且校验通过？"}
    D -->|否| E["发送 NAK，排空残留输入"]
    E --> B
    D -->|是| F["锁定写窗口，发送 ACK，等发送结束"]
    F --> G["地址 0 启动 TinyOS"]
    F --> H["地址 0 启动 Rider"]
    G -->|reboot 或 BTNC| A
    H -->|q 或 BTNC| A
```

<a id="uart-roles"></a>

### 串口在下载和运行时分别做什么

板上只有一组 UART RX/TX。主机收到 ACK 后，[下载工具](../scripts/download.py)在同一端口进入终端模式。此时谁解析输入、谁发送结果，取决于正在执行的镜像。

| 执行阶段 | 电脑发往板子 | 板子发往电脑 |
|---|---|---|
| [Boot ROM](../software/boot/bootloader.c) | RV01 或 RV02 二进制帧 | `READY`、ACK 或 NAK |
| [独立 Rider 镜像](../tests/c/rider.c) | 单字符 `?` 或 `q`，无需回车 | 当前开关、LED、SEG 的十六进制值，或复位提示 |
| [TinyOS Shell](../software/apps/shell.c) | 按行发送 `run rider`、`info`、`fib 30`、`run prime 30000` 等命令 | GPIO 快照、计算结果、后台任务通知 |
| [在线加载器](../software/apps/load.c) | 在 `APP READY` 之后发送 AP03、AP02 或 AP01 | 安装成功返回 `APP OK`，接收失败返回 `EIO` |

**计算结果和事件。** [内核](../software/kernel/kernel.c)保留四个任务槽和协作式轮转。PID 0 的 Shell 通过 `WAIT_EVENT` 等待串口字符、任务退出或后台消息，`GETC` 只读取字节。普通后台任务调用 `GETC`、`PUTC` 或 `WAIT_EVENT` 会返回 `EPERM`。任务事件在内存中传递，不消耗 UART 接收字节。Shell 输出后会恢复提示符和正在编辑的输入行。

[素数程序](../software/programs/prime.c)等应用通过 `WRITE` 输出字符，`EXIT` 提交退出码。`req(NOTIFY, value)` 可提交数值消息，每个后台槽有一个待取消息位置，正常退出结果优先。长任务必须定期 `yield()` 或休眠。所有任务共用 M 态地址空间，由 Shell 统一管理串口，应用应避免直接操作 MMIO。

**设备归属。** [拨码排序](../software/apps/sort.c)用 `run swsort` 启动，经系统调用写数码管。`run blink` 占用 LED。需要这两项设备的 [dice.c](../software/programs/dice.c) 通过 AP02 或 AP03 声明需求。增强终端输入 `dice` 会自动装入并启动，启动时才尝试同时取得两项设备。若手动 `load`，用 `run app` 启动刚装入的镜像。任何一项被占用都会使启动返回 `EBUSY`。用 `gpio` 查看持有者，停止任务会清零并释放仍由它持有的输出。

**两种 Rider。** 在 TinyOS 提示符输入 `run rider`，Shell 通过 SPAWN 创建[内置任务](../software/apps/rider.c)。调度器从镜像中的函数地址启动它，每轮通过 SLEEP_MS 让出 CPU。用 `info` 查看灯型，用 `kill PID` 退出。另一个入口是[裸机下载](BoardResults.md#rider-demo)，在 Boot 的 READY 状态下从 PowerShell 运行 `.\uart.cmd COM12 rider`。该命令替换整份镜像，裸机版才使用 `?` 和 `q`。

### 在线应用握手和错误恢复

1. 终端查询 `slots NAME` 后选择可写分区，按名启动使用 `load N NAME`，手动保留使用 `load N NAME keep`。板端复核分区和名称。整块包仍用 `load`，有在线程序运行时返回 `EBUSY`。
2. 只有收到完整的 `APP READY` 行才发送应用包。AP03 使用分区链接，`load 路径` 默认生成 AP03，`load --full 路径` 从源码生成 AP02，兼容的 AP01 包不带名称或设备位。Boot 的 `READY` 不能触发应用下发。
3. 接收期间，Shell 可让出 CPU，内置任务仍会运行。加载器对每个字节等待约 1 秒。硬件的应用 IMEM 全局切换写入和取指，接收期间暂停调度已加载应用。首个完整指令字写入之前的失败不会覆盖原应用。其后发生超时或 CRC 错误，只有相交的应用镜像失效。其他分区在恢复执行状态后继续运行。
4. 接收失败时板端丢弃残留输入，连续静默约 50 ms 后回复 `EIO: previous app kept` 或 `EIO: reload app`，分别表示旧程序仍可执行或需要重新加载。主机不自动重发。回到 `tinyos >` 后用 `appinfo` 查询镜像状态。成功时板端返回 `APP OK\r\n` 和提示符，用户再按名称或 `run app` 启动程序。

## 2. 取指与访存分开译码

以下是 Live 串口模式的字节地址，区间包含两端。取指和数据访问用独立总线，同一数值地址可指向不同的物理内存。课程版 RV01 镜像只用系统 IMEM 和系统写窗的前 8 KiB。

| 总线 | 地址范围 | 用途 |
|---|---|---|
| 取指 | `0x00010000–0x00010FFF` | 4 KiB Boot ROM，复位入口 `0x00010000` |
| 取指 | `0x00000000–0x00003FFF` | 16 KiB 系统 IMEM，系统入口 `0x00000000` |
| 取指 | `0x00004000–0x00004FFF` | 4 KiB 在线应用 IMEM，入口 `0x00004000` |
| 数据 | `0x00000000–0x00000FFF` | 只读 Boot 常量 |
| 数据 | `0x00001000–0x00001FFF` | Boot 临时变量和栈，交接后用作 2 KiB 应用初始快照与 2 KiB 工作数据 |
| 数据 | `0x00002000–0x00003FFF` | 高 8 KiB DMEM，供内核和任务使用 |
| 数据 | `0x10000000–0x10003FFF` | Boot 写系统 IMEM，锁定后关闭 |
| 数据 | `0x10004000–0x10004FFF` | 仅应用装载期间开放的独立写窗 |
| 数据 | `0x40000000–0x4000000F` | 拨码开关、按键、LED 和数码管 |
| 数据 | `0x40000010–0x40000027` | UART、启动控制和在线应用控制寄存器 |

### 2.1 同步读的地址和响应

原有 [rom_sp](../rtl/soc/rom_sp.v) 只取地址低位。新设计要先对完整地址判区，再取各自的字索引。不能沿用统一的 `imem_addr - RESET_PC` 后截位，否则越界地址可能绕回有效程序。非映射取指返回非法指令字 `0x00000000`，非映射数据读返回零、写忽略。

- **IF 请求**。仅在 `imem_en=1` 的上升沿锁存本次来源，下一拍用该标志选择 ROM 或 IMEM 的同步输出。暂停时保持来源与输出。EX 重定向到 0 时，目标 PC 与目标指令必须同拍出现。锁定前禁止从应用 IMEM 取指，防止执行半包。
- **数据读**。用 `dmem_re` 和 `dmem_addr` 选中设备，沿上同时保存来源和本次读值，下一拍给 MEM。沿用 [mem_stage](../rtl/mem_stage/mem_stage.v) 的一拍响应约定。连续读 RAM、UART 和开关时，不能用下一条指令的地址选择上一条的返回值。
- **数据写**。用 `dmem_en`、`dmem_st_addr` 和 `dmem_we` 译码，写入 `dmem_wdata`。两个 IMEM 写窗只接受对齐整字写。系统写窗仅在 Boot 尚未锁定时开放。独立应用写窗要求 Boot 已锁定且应用区处于加载状态。进入执行状态后关闭应用写窗，才允许从应用区取指。

### 2.2 Boot 运行时的数据

Boot 必须单独链接。取指 ROM 无法响应 C 代码访问字符串、常量表时产生的 `lw/lbu`。将 Boot 的 `.rodata/.srodata` 放在低 DMEM 的 `0x0000–0x0FFF`，随位流预置，硬件屏蔽对该段的写。其余 `0x1000–0x1FFF` 留给 Boot 的零初始化变量和向下增长的栈，初始 `sp=0x2000`。

复位不会重装 BRAM。链接时拒绝非空的有初值可写段，所有可写静态变量从零起步，每次进入 Boot 都清自己的 `.bss`。检查 ROM、常量、变量和预留栈各自的大小。下载过程按字流式写入，无需保存整帧。若沿用应用的栈顶 `0x4000`，数据段下载会覆盖正在运行的 Boot 栈。

启动固件集中在 `software/boot/`。由 `boot.ld` 声明上述区域和容量断言，`boot_start.S` 建栈并清零，`bootloader.c` 负责轮询和校验。[构建脚本](../scripts/build_system.py)按 Boot 入口 `0x10000` 和系统入口 `0` 分别核对 ELF。Boot 导出独立的 ROM 和低半区 DMEM 初始化文件，ROM 第一个字对应 `0x10000`，数据文件第一个字对应地址零。板级综合使用的 DMEM 初始化文件把未用区域补零。

## 3. UART 硬件与寄存器

按 [Digilent Basys 3 主约束](https://github.com/Digilent/digilent-xdc/blob/master/Basys-3-Master.xdc) 将 FPGA 的 `uart_rx` 接 B18，`uart_tx` 接 A18，均用 LVCMOS33。在两层顶层端口和 [XDC](../fpga/constraints/basys3.xdc) 同步增加连接。串口使用 **115200、8N1、无流控**，空闲高，低起始位，8 位数据低位先发，1 位高停止位。RX 先两级同步，半位处确认起始位，随后在各位中心采样。50 MHz 下每位取 434 个周期，使用计数使能，避免再造时钟域。

### 3.1 位时序与队列

- RX 复位时两级同步器置高。检测同步后的下降沿，等待 217 拍复查，已变高则视为假起始位。仍为低则再过 434 拍采样 bit 0，随后每 434 拍采样下一位，bit 7 后再过 434 拍检查停止位。只有正确停止位产生单拍入队请求。
- TX 空闲时保持高电平，有数据时锁存并弹出队头。起始位、八个数据位、停止位各保持 434 拍。最后一个停止位计满后才允许报告空闲或进入下一字符。复位清队列、计数器和错误位，TX 回到高电平。
- RX、TX 各设 16 字节 FIFO。读写指针各 4 位，水位计数 5 位，范围 0…16。用实际入队和出队事件更新指针，二者同时生效时水位不变。满队列允许本拍先出队再入队，返回旧队头。空队列无组合旁路。

### 3.2 读写约定

驱动使用对齐的 32 位 `volatile` 读写，新增寄存器只接受字对齐且写掩码为 `1111` 的写入。保留位和只写寄存器读零，写入只读位无效。外设没有总线等待信号，软件必须先读状态再收发。

| 地址 | 寄存器 | 访问语义 |
|---|---|---|
| `0x40000010` | `UART_RXDATA` | 只读。低 8 位为队头，空读返回零 |
| `0x40000014` | `UART_TXDATA` | 只写。低 8 位入队，满时写忽略 |
| `0x40000018` | `UART_STATUS` | 只读。读取无副作用 |
| `0x4000001C` | `UART_CTRL` | 写 1 清除对应错误位，写 0 保持 |
| `0x40000020` | `BOOT_CTRL` | 位 0 锁定系统 IMEM 写窗口，位 1 请求 SoC 软复位 |
| `0x40000024` | 在线应用区控制 | 只写。0 关闭，1 加载，2 执行。进入执行状态必须先处于加载状态，见 [soc_top.v](../rtl/soc/soc_top.v) |

| STATUS 位 | 为 1 时的含义 |
|---|---|
| 0 | RX 非空，可读取一个字节 |
| 1 | TX 未满，可写入一个字节 |
| 2 | 接收溢出，保留已排队数据，丢弃新字节 |
| 3 | 停止位错误，丢弃该字符 |
| 4 | TX FIFO 已空，移位器也已送完最后一个停止位 |

只有命中 RXDATA 的有效读请求才弹出一次。读沿锁存**弹出前**的队头，空队列同拍收到新字节时，本次读零，新字节留给下次。软件只用 `lw` 读取 RXDATA。总线不向外设传递 Load 宽度，不能依靠窄读来窥视队头。错误位保持到复位或向 CTRL 对应位写 1，清除与新错误同拍时保留新错误。Boot 在接收期间和校验结束时都检查错误，任何一次置位都拒绝本帧。

连续接收时，每个字符约隔 4340 个 CPU 周期。空 FIFO 可容纳约 1.39 ms 的输入，超过这一时间仍不取数就有溢出风险。接收循环要边读边校验，不能在每个字节之间阻塞打印。验收时同时检查持续吞吐和最长一次停止取数的时间。

## 4. RV01 与 RV02 下载协议

### 4.1 帧格式与打包

Boot 初始化后发送 ASCII `READY\r\n`，共 7 字节。等候期间每秒重发一次，收到首字节后停止提示。主机见完整提示再发一帧，所有多字节整数按小端排列。TinyOS Live 使用 RV02，独立测试向量保留 RV01。

| 内容 | RV01 偏移与长度（B） | RV02 偏移与长度（B） |
| --- | --- | --- |
| 帧头 `<4sII` | 0 起，12 B，`RV01`、8192、8192 | 0 起，12 B，`RV02`、16384、8192 |
| IMEM 原始字节 | 12 起，8192 B | 12 起，16384 B |
| DMEM 高半区原始字节 | 8204 起，8192 B | 16396 起，8192 B |
| 前面所有字节的 CRC32 | 16396 起，4 B | 24588 起，4 B |
| 总长 | 16400 B | 24592 B |

IMEM 由 `0x10000000` 起的写窗写入，DMEM 由 `0x2000` 起写入。使用构建工具的 `system_images(elf)` 返回值，载荷取 `rom + ram[0x2000:0x4000]`。两个文件的文本行不能直接发送。若从 `.hex` 转换，每行先还原为 32 位数，再按低字节在前输出，DMEM 从第 2049 行开始。未用指令字填 `0x00000013`，数据补零。

Boot 先核对全部 12 字节帧头，长度必须精确匹配，写地址由固定基址和有界计数器产生。每收四字节合成一字后执行 `sw`，同时增量校验。CRC 与 [Python zlib.crc32](https://docs.python.org/3/library/zlib.html#zlib.crc32) 一致。板端按位实现时初值为 `0xFFFFFFFF`，依次异或输入字节到低位，每位右移，移出的位为 1 时异或 `0xEDB88320`，末尾取反。CRC 检查传输差错，无法鉴别程序来源。

### 4.2 应答、重试和终端

主机端以 `python3 scripts/download.py --port COM5 build/system/tinyos.elf` 启动。端口名按实机调整，先关闭占用同一端口的串口助手。工具应先校验 ELF 架构、入口、各段界限和镜像大小，再发送数据。连接后若显示正在运行的内核终端，可按 BTNC 回到 Boot。主机不应在未见握手时发送探测字符串，以免被内核当成命令。

1. `scripts/download.py` 独占串口。收到 READY 后用二进制模式发包，禁用回显、换行转换和软件流控。按 115200 8N1 计算，RV01 单向发送约需 1.424 秒，RV02 约需 2.135 秒，不含握手、重试和启动。
2. 首字节后若相邻字节间隔达到 1 秒，或头、UART 状态、CRC 任一检查失败，Boot 发送单字节 NAK（`0x15`），保持禁止启动，持续丢弃残余输入，连续静默 250 ms 后清错误并重新发送 READY。可用 `mcycle` 低 32 位无符号差值计时，门限分别为 5000 万和 1250 万拍。
3. 主机只在 NAK 和新 READY 都收到后重发整帧，最多重试两次。等应答时可跳过排队的完整 READY 行。发送完毕后 3 秒仍未获应答则停止，提示按 BTNC 重新握手，避免 ACK 丢失时向已启动内核灌入二进制。
4. 成功时 Boot 发送单字节 ACK（`0x06`）。主机从该字节之后切换到同一串口的交互终端，保留同次读取中紧随 ACK 的内核输出。增强终端还负责编辑、补全和在线应用上传，收到 `READY` 也不自动发包。用户执行 `reboot` 后，可退出终端并再次运行下载命令，接收下一条 READY。

接收方严格按字段长度消费字节。即使镜像内部出现 READY、ACK、NAK 或换行，也按普通数据处理。接收窗口内禁止板端打印进度文本，避免混入应答。实际联调时可在主机侧记录已发字节数、耗时和计算得到的 CRC，便于区分串口失步与镜像打包错误。

## 5. 交接与复位

Boot 收齐并通过校验后，向 `BOOT_CTRL` 写 `1`。位 0 写 1 置位，读回为 1 表示锁定，写零不能解锁。确认锁定后才发 ACK，等待 STATUS 位 4，再执行 `jalr x0, 0(x0)`。最后的 IMEM 写与首次取指被明确隔开。此配置没有指令缓存，取指由跳转重定向，不能插入当前译码器不支持的 `FENCE.I`。

内核入口重设栈、清自身 `.bss`、设置 `mtvec` 并启动任务。Rider 则经 [start.S](../tests/asm/start.S) 设置栈、清 `.bss` 后进入 `main`。Boot 跳转不会自动清 GPR、CSR 或计数器。性能统计应在内核开始后另取基准，排除串口等待和 Boot 执行时间。

TinyOS 的 `reboot` 和 Rider 的 `q` 都先将最后一条消息排入发送队列，再向 `BOOT_CTRL` 写 `2` 并原地等待。硬件锁存复位请求，位 1 读回为 1，拒绝新 TX 入队，待 TX 完全空闲后复位 CPU、UART、外设和写锁，保留板级时钟。复位清除两位控制状态。BTNC 可强制复位，无须等待串口。两条路径都从 Boot ROM 重新接收，禁止直接运行残留镜像。Rider 的 `main` 不返回，因而不会执行测试入口末尾用于停机的 `EBREAK`。

## 6. 可复核的联调向量

下例生成一个完整测试帧。程序从 `0x2000` 读首字，写入 LED 后原地循环。它同时检查指令字节序、高半区切片和 MMIO。仅用于检查下载链路，不包含任务调度。

```python
import struct
import zlib

header = struct.pack("<4sII", b"RV01", 8192, 8192)
code = (0x000022B7, 0x0002A303, 0x400003B7, 0x0063A423, 0x0000006F)
imem = struct.pack("<5I", *code) + struct.pack("<I", 0x13) * 2043
data = struct.pack("<I", 0xA55A) + bytes(8188)
body = header + imem + data
crc = zlib.crc32(body)
frame = body + struct.pack("<I", crc)
assert len(frame) == 16400 and crc == 0xCCBFF58E
assert frame[-4:] == bytes.fromhex("8e f5 bf cc")
```

预期收到 ACK，随后 LED 为 `0xA55A`。将帧偏移 8204 的 `0x5A` 改为 `0x5B` 并保留旧校验，重算值为 `0x79D9036C`，应收到 NAK，且不能从应用入口取指。再验证错误长度、半包超时、FIFO 溢出、锁后写入无效、取指暂停及两种复位后重装。记录方法见[验证与验收](SystemValidation.md)。
