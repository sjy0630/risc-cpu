# Development — 分工、开发与验收计划

> v2.1 拆分审阅稿 | 保留 v2.0 的 A/B/C 分工。当前未指定成员姓名、绝对截止日期、板卡及工具版本；按 M0–M4 里程碑推进，待团队共同确定日历。所有验收项均未完成。

## 1. 团队分工

| 成员 | 技术主线 | 模块与交付物 | 独立验证职责 |
|---|---|---|---|
| A | 前端与流水线控制 | `pc_bpu.v`、`decoder.v`、`imm_gen.v`、`regfile.v`、`hazard_unit.v`、`forwarding_unit.v` | 译码真值表、立即数、GPR、BTB/BHT、前递、Load-Use/RAW/结构冒险、Stall/Flush |
| B | 后端执行与特权状态 | `alu.v`、`branch_resolve.v`、`mul_div.v`、`lsu_align.v`、`csr_file.v` | ALU/分支、乘除边界、LSU 对齐、CSR 与异常语义 |
| C | 顶层集成与系统验证 | `riscv_defines.vh`、`pipe_regs.v`、`cpu_top.v`、`soc_top.v`、BRAM/MMIO、`tb_top.v`、脚本 | 模块空壳与顶层集成、存储时序、整核回归、参考模型适配、FPGA 综合上板、性能统计 |

A/B 各自负责模块级 Testbench 与修复，不将所有 bug 留给 C。C 从第一天搭建最小顶层、仿真入口与回归框架。公共接口修改必须由受影响的成员评审；没有指定单独项目负责人，M0 共同签核。

### 跨模块协作责任

| 事项 | 主责 | 配合 |
|---|---|---|
| PC 与 BRAM 首拍、Stall/Redirect | A | C |
| Load-Use、前递与单端口冲突 | A | B/C |
| M 握手与流水线释放 | B | A/C |
| CSR 串行化、停止/异常事件 | B | A/C |
| WB 数据汇聚、段间字段和 debug | C | A/B |
| 测试失败定位和修复 | 对应模块负责人 | C 提供最小复现，必要时全员 |

## 2. 渐进开发里程碑

与原 v2.0 一致保留 M0–M4，但 M1 只要求 P0 基础模块通过测试；M/CSR 不得成为基础整核启动的前置依赖。每次合并保持既有回归通过。

| 里程碑 | A | B | C | 退出标准 |
|---|---|---|---|---|
| M0 接口与存储验证 | 取指/冒险时序、BPU 参数 | 执行/访存/握手/CSR 语义 | 端口空壳、RAM TB、工具链、地址映射 | 三人签核 Interface；固定延迟波形正确；最小汇编可生成镜像并载入 |
| M1 基础模块 | 静态 PC、译码、Imm、RegFile、Hazard、Forwarding | ALU、Branch、LSU | 四组寄存器、最小顶层、单元/整核脚本 | P0 单元测试通过；空壳/已实现模块集成可编译 |
| M2 RV32I 整核 | Load-Use、分支冲刷、前递/无前递 | ALU/LSU/Branch 回归 | 基础指令程序、整核自动回归、最小 FPGA 综合冒烟 | 基础算术、访存、循环、调用/返回、冒险测试通过 |
| M3 M + 动态预测 | BTB/BHT 两种动态模式、预测统计 | M 单元和整核边界测试 | 合入 M/BPU；跑适配后的 rv32ui-p、rv32um-p；记录未支持项 | M 与预测正确性测试通过；P0 回归不退化 |
| M4 CSR、上板与性能 | 系统串行化/停机回归、预测分析 | CSR/ECALL/MRET、计数器 | DiffTest 适配、MMIO、FPGA 上板、四配置跑分 | 已约定 CSR 测试通过、整核回归、可复现演示和性能报告 |

建议工期按实际课期分配：M0 尽快；在整个可用时间约前半段完成 M2，随后合入 M3，最后阶段保留足够时间给 M4/板级调试。若时间不足，优先保住已验收的 P0/P1，不把未完成的 P2 描述为已支持。上板风险较高，M2 即开展综合与存储初始化冒烟测试，而不是全部留到最后。

## 3. M0 冻结清单

- [ ] A/B/C 共同确认 [Architecture.md](Architecture.md) 的功能边界与优先级。
- [ ] 同意 [Interface.md](Interface.md) 的 v2.1 修订项，发布实际 Verilog module 端口空壳；公共宏由 C 维护。
- [ ] IMEM/DMEM 最小 TB：复位首地址、同步一拍读、禁用保持、重定向、字节写、相邻 Store/Load。
- [ ] 确定 FPGA 型号、时钟、RAM 容量、地址映射、MMIO 与初始化文件格式；明确超范围处理。
- [ ] 确定 BTB/BHT 表项数量、M 运算延迟策略、CSR 清单及停机规则。
- [ ] 确定模拟器（如 Icarus Verilog/Verilator 或 Vivado Simulator）、RISC-V GCC、链接脚本及测试镜像生成流程，并记录版本。
- [ ] 确定 riscv-tests 版本、实际适配列表、测试成功/失败判据（自定义 EBREAK 与上游 tohost/signature 方式区别）、超时上限。
- [ ] 确定参考模型（如 Spike）与 debug/store/trap 事件比对方法；制定不支持指令的清单，不默默跳过失败。
- [ ] 确定 Git 仓库协作方式、每个里程碑具体截止时间和演示要求。

## 4. 测试计划与验收

| 测试 | 必测场景 | 负责人 |
|---|---|---|
| IF/预测 | 首条 PC=RESET_PC；Stall 保持；Redirect 与 Stall 同拍；预测错误目标；BHT 饱和、BTB tag 冲突 | A/C |
| Decoder/Imm/GPR | 所有支持编码与非法 funct；B/J 负偏移；CSR zimm；x0；WB 同拍旁路 | A |
| Hazard/Forwarding | 新 MEM 写者优先；MEM Load 不可误选旧 WB；源字段假依赖；Load→ALU/Store 地址/Store 数据；Store→Load；关闭前递 RAW | A/C |
| ALU/Branch | 有符号/无符号比较、算术右移、JAL/JALR、对齐错误、错误路径 Store 不写 | B/C |
| M | MULH/MULHSU/MULHU；正负数除余；除零、有符号溢出；启动周期不能穿透；连续 M；复位中断 | B/A/C |
| LSU/BRAM | 所有 byte lane、符号/零扩展、SH/SW/SB 掩码、自然对齐、读写互斥 | B/C |
| CSR/Stop | CSR 旧值与读写掩码；非法 CSR；ECALL 不退休；MRET；EBREAK/故障后年轻 Store/CSR 不提交；计数器写优先 | B/C |
| 整核 | 算术、循环、函数调用、访存、自定义汇编、适配的 rv32ui/rv32um | C，A/B 修复 |
| FPGA | 程序镜像、复位、实际时钟、IO/MMIO、综合时序与利用率 | C/全员 |

自动回归必须区分 PASS、FAIL、TIMEOUT、SKIP（记录原因）。`riscv-tests` 是功能测试集合，不等于完整 ISA 合规认证；其测试环境与启动地址、CSR、tohost/signature 约定须适配。每个里程碑保留可复现命令、配置、工具版本与关键日志。

## 5. 性能对比（同一程序、同一功能配置）

| 配置 | ENABLE_FORWARDING | BPU_MODE | 说明 |
|---|---:|---:|---|
| Baseline | 0 | 0 | 纯 RAW Stall，静态不跳转；保留 GPR 同拍旁路 |
| Config A | 1 | 0 | 完整前递，静态不跳转 |
| Config B | 1 | 1 | BTB + 1-bit BHT |
| Config C | 1 | 2 | BTB + 2-bit BHT |

推荐程序：依赖链、循环/分支密集、Load/Store 密集与混合裸机程序。使用相同编译选项、输入、地址映射、M/CSR 功能开关、BTB 容量及冷启动条件；先确认结果一致，再比较性能。不同配置均通过适用回归才有比较意义。

| 指标 | 统计口径 |
|---|---|
| Cycles / Retired | TB 统一从复位释放首个运行边沿到 stop 提交边沿；记录采样边界；普通退休数不含 ECALL、气泡、停机标记 |
| CPI / IPC | cycles / retired；retired / cycles（分母为 0 则不报告） |
| 预测准确率 | 正确预测下一 PC 的已结算条件分支/JAL/JALR 数 ÷ 同类有效结算指令数；分母为 0 则 N/A |
| 冒险周期 | 对实际采用的控制原因分类：RAW/Load-Use、端口冲突、M 等待、系统串行化；重定向事件另记，避免重复累加 |
| FPGA | 同器件/工具/约束下记录 LUT、FF、DSP、BRAM、WNS、实际时钟；Fmax 若由时序裕量估算须注明，不把估算当实测 |

如果预测/前递增加组合逻辑延迟，结合 CPI 与时钟分析实际执行时间；不能只看 CPI。报告不填虚构性能数字。

## 6. 协作与交付规范

建议 `main` 保持可编译、回归通过，各成员用短期 feature 分支（例如 `feat/decoder`），通过 PR 合入。提交附简短变更说明、测试命令/结果；接口修改同步更新 Interface 并经受影响者评审。各成员自测后交给 C 集成。发现 bug 提供最小汇编或 TB、预期/实际行为、波形及配置。

最终交付：RTL、公共宏、模块 TB、整核 TB、测试程序和脚本、板级约束/SoC、回归记录、四配置性能结果、演示材料，以及这三份工程文档和 README。发布前更新 README 的真实进度和实际运行命令。
