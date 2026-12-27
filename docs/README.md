# 项目文档

[项目首页](../README.md) · [测试数据和日志](evidence/README.md)

## 运行与复现

| 任务 | 说明 |
| --- | --- |
| 首次在 Basys3 上运行 TinyOS | [构建与部署](LiveC.md#deploy) → [连接串口](UserManual.md#guide-01) → [运行示例](UserManual.md#guide-03) |
| 使用 TinyOS Live v1.5 | [完整手册](UserManual.md) · [命令速查](UserManual.md#guide-a) · [快捷键与错误码](UserManual.md#guide-b) |
| 加载自己的 C 程序 | [程序入口和交互参数](UserManual.md#guide-04) · [接口](UserManual.md#guide-05) · [示例](../software/programs/) |
| 运行裸机程序与仿真 | [程序与镜像](Programs.md) · [测试台](../tb/README.md) · [补充指令测试](../tests/trace/) |
| 生成 Vivado 工程 | [工程配置](Workflow.md) · [独立工程与课程包](Workflow.md#submission) |

## 设计资料

| 主题 | 入口 |
| --- | --- |
| 流水线与硬件 | [阅读 RTL](../rtl/README.md) · [架构](Architecture.md) · [接口和时序](Interface.md) · [执行后端](Backend.md) |
| 启动与内核 | [系统总览](System.md) · [UART 和 Boot](UartBoot.md) · [系统调用与调度](Kernel.md) |
| 终端和应用 | [Shell](Shell.md) · [应用分区和协议](LiveC.md#protocol) · [版本记录](CHANGELOG.md) |
| 开发过程 | [分工、里程碑与测试范围](Development.md) · [Git 协作](Workflow.md) |

## 如何区分实验结果

当前串口版的时序和资源见[最终配置](Timing.md#uart-final)，三个应用分区的装载和回收见 [v1.5 实板记录](BoardResults.md#live-v15)。[系统验证](SystemValidation.md)列出了仿真与上板的判据。

[分支预测专项实验](Performance.md)记录 2026-12-23 的测试配置。[v1.2 矩阵计时](BoardResults.md#live-v12)使用另一版固件。对照时请同时核对程序镜像、硬件开关和计时区间。
