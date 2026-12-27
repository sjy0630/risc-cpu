# 验证记录

[系统验证方法](../SystemValidation.md) · [实板结果](../BoardResults.md) · [布局布线](../Timing.md)

| 版本或实验 | 可核对的内容 | 记录 |
| --- | --- | --- |
| TinyOS Live v1.5 | UART 引脚仿真、三个应用共存、卸载与分区复用 | [联合日志](tinyos-v15-load.txt) |
| TinyOS Live v1.4 / v1.3 | AP03 并发加载、旧格式兼容与错误恢复 | [v1.4](tinyos-v14-sim.txt) · [v1.3](tinyos-v13-sim.txt) |
| TinyOS Live v1.2 | 矩阵计时、板上程序、主机测试与实现 | [矩阵](shell-v12-matrix.txt) · [板测](shell-v12-board.txt) · [装载](shell-v12-live.txt) · [主机](shell-v12-unittest.txt) · [实现](shell-v12-implementation.txt) |
| 早期 Live 与课程基线 | 四任务、外设与串口启动 | [四任务](four-tasks.txt) · [应用演示](apps-session.txt) · [串口](uart-session.txt) · [早期 Live](live-board.txt) |
| 2026-12-23 性能实验 | 分支预测、时序对照和 ISA 回归 | [数据与专项报告](perf-2026-12-23/) · [实验方法](../Performance.md) |
| XSim 调试 | 历史仿真界面 | [截图](xsim.jpg) |

v1.5 日志保留了一行 v1.4 版本回显。判定本次板上结果时，可核对后续启动横幅、交互式 `version` 输出、系统帧 CRC32 `083EEA79` 及末尾的 PASS 记录。

性能实验的 XSim 文本日志用 `./` 代替原机器的仓库绝对路径，测试命令、周期数和判定结果均保留。

性能专项报告的 DOCX 和 PDF 均不在 MIT 授权范围内，详见[项目许可证说明](../../README.md#license)。
