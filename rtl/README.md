# 从一条指令读懂流水线

先打开 [cpu_top.v](core/cpu_top.v)，按 `u_if → u_if_id → u_id → u_ex → u_mem → u_wb` 读一遍。第一次可以跳过信号声明和末尾的控制单元。看一条指令时，先确认这一拍的 `valid` 和 `pc`，再跟操作数。

## 去哪个文件找

| 想看什么 | 入口 | 主要实例或信号 |
|---|---|---|
| 复位后读哪条指令、预测错了怎么办 | [pc_bpu.v](if_stage/pc_bpu.v) | `u_if`，`if_pc` 与 `imem_addr` |
| 译码、读寄存器、拼立即数 | [id_stage.v](id_stage/id_stage.v) | `u_id.u_decoder`、`u_id.u_regfile`、`u_id.u_imm_gen` |
| 实际用哪个操作数、什么时候跳转 | [ex_stage.v](ex_stage/ex_stage.v) | `u_ex.rs1_fwd`、`u_ex.rs2_fwd`、`u_ex.u_branch` |
| 乘除法、CSR | [mul_div.v](ex_stage/mul_div.v)、[csr_file.v](system/csr_file.v) | 开启对应参数时才生成 `u_ex.gen_m` 和 `u_ex.gen_csr` |
| Load 发地址、Store 写数据、符号扩展 | [mem_stage.v](mem_stage/mem_stage.v) | `ex_load_en`、`u_mem.store_en`、`u_mem.mem_load_data` |
| 最后写了哪个寄存器 | [wb_stage.v](wb_stage/wb_stage.v) | `wb_rd`、`wb_data`、`wb_we`、`wb_inst_retire` |
| 哪一级暂停或冲刷 | [hazard_unit.v](control/hazard_unit.v) | `u_hazard`，`stall_*` 与 `flush_*` |
| 选择哪条前递路径 | [forwarding_unit.v](control/forwarding_unit.v) | `u_forward`，`fwd_a_sel`、`fwd_b_sel`、`fwd_mem_sel` |
| EBREAK 或故障后，如何让较老指令完成 | [stop_control.v](control/stop_control.v) | `ex_stop → stop_pending → halt` |
| 外设、拨码开关和数码管 | [soc_top.v](soc/soc_top.v) | `u_cpu`、`g_fixed.u_imem`、`u_dmem`、`u_mmio`、`u_seg` |

### 名字表示数据当前在哪一级

四组寄存器仍定义在 [pipe_regs.v](core/pipe_regs.v)，原有端口和测试台都保留。下表实例路径从 `cpu_top` 开始。每组只锁存一次。

| 边界 | 实例 | 以 PC 为例 |
|---|---|---|
| IF/ID | `u_if_id` | `if_pc → id_pc` |
| ID/EX | `u_id.u_id_ex` | `id_pc → ex_pc` |
| EX/MEM | `u_ex.u_ex_mem` | `ex_pc → mem_pc` |
| MEM/WB | `u_mem.u_mem_wb` | `mem_pc → wb_pc` |

`if_pc` 是当前返回的指令地址，`imem_addr` 是正在请求的下一地址。发生停顿时优先看 `imem_en`。看退休指令用 `debug_wb_valid`，看实际写寄存器用 `debug_wb_rf_we`，两者在 Store、分支或写 x0 时不同。

### ID 到 EX 的控制接口

保留 Verilog-2001。ID/EX 内部 34 个原始字段在跨模块时合并为 24 个端口。只组合以下五组紧密相关的字段，两端各用一次显式拼接。波形中可以直接查 `u_ex.ex_alu_op` 等解包后的名称。PC、数据、寄存器号、访存、冒险和握手信号保持独立。

| 接口 | 位宽 | 从高位到低位，省略 ex_ 前缀 |
|---|---|---|
| `ex_alu_ctrl` | 6 | `alu_op, alu_src_a, alu_src_b` |
| `ex_branch_ctrl` | 6 | `is_branch, branch_op, is_jal, is_jalr` |
| `ex_md_ctrl` | 4 | `is_md, md_op` |
| `ex_csr_ctrl` | 15 | `csr_addr, csr_op, csr_imm_en` |
| `ex_sys_ctrl` | 3 | `is_ebreak, is_mret, illegal_inst` |

## 第一次看波形，跟这两条指令

[整核测试](../tb/core/tb_top.v) 的第一个程序里，PC 为 0x0C 的 `lw x3,0(x0)` 紧跟着 PC 为 0x10 的 `sw x3,4(x0)`。选择 `tb_top.baseline.dut`，从 Load 进入 EX 开始看。

| 周期 | EX | MEM | WB | 要看的信号 |
|---|---|---|---|---|
| T | lw | 气泡 | 较老的 sw | `ex_load_en=1`，Load 发出地址 0。下一条只依赖 Store 数据，因此 `stall_id=0` |
| T+1 | sw | lw | 气泡 | `mem_forward_valid=0`，Load 的地址不能作前递值。下一条又是 Load，单端口冲突使 `stall_id=1` |
| T+2 | 气泡 | sw | lw | `fwd_mem_sel=1`，写地址 4，`dmem_wdata=12`，`dmem_we=1111` |

再看 PC 为 0x14 的 `lw x4,4(x0)` 和 0x18 的 `add x5,x4,x1`。这次 ADD 在 EX 就需要结果，所以要多等一拍。关掉前递时可选择 `tb_top.no_fwd.dut` 对照。

## 仿真

在已配置 Vivado 2019.1 的命令行进入仓库根目录，用 Python 3 执行。第一条命令只跑三个集成测试，第二条跑全部测试。日志保存在 `build/sim/`。按目录运行和测试台位置见[测试台索引](../tb/README.md)。

```sh
python scripts/run_sim.py tb_if tb_top tb_soc
python scripts/run_sim.py
```

- [tb_if](../tb/if_stage/tb_if.v) 验证同步 BRAM 的首拍、暂停、重定向、停取、2-bit 饱和和 BTB 同索引替换。
- [tb_top](../tb/core/tb_top.v) 同时跑静态预测、无前递、1-bit、2-bit 加 M/CSR 四种配置。检查退休次数、访存互斥、控制流与故障停机。M、CSR、ECALL/MRET 只在最后一种配置下启用。
- [tb_soc](../tb/soc/tb_soc.v) 固定加载默认演示。自定义双镜像由 [isa_soc](../tests/isa/isa_soc.v) 验证，详见 [程序构建与回归](../docs/Programs.md)。

## 默认演示程序

[串口模式](../docs/UartBoot.md)使用 `g_boot.u_rom`、`g_boot.u_imem`、`g_boot.u_uart`，从 `0x10000` 启动。锁定后才能从应用区取指。

固定模式的 [prog.hex](../tests/mem/prog.hex) 每行一个 32 位指令字。IMEM 从 `RESET_PC` 起放 2048 个字（8 KiB），取指地址按容量回绕。独立的 DMEM 有 4096 个字（16 KiB），覆盖 0x0000 至 0x3FFF，未映射的数据地址读零、写忽略。[MMIO](soc/mmio.v) 占用 0x40000000 至 0x4000000F。读响应延后一拍，所以 SoC 同步保存了读源选择。

```asm
    lui  x1, 0x40000
loop:
    lw   x2, 0(x1)      # 读拨码开关
    sw   x2, 8(x1)      # LED 显示原值
    andi x3, x2, 255
    srli x4, x2, 8
    add  x5, x3, x4     # 高字节 + 低字节
    sw   x5, 0(x0)
    lw   x6, 0(x0)      # 经 DMEM 读回
    sw   x6, 12(x1)     # 数码管以十六进制显示结果
    jal  x0, loop
```

例如开关输入 0x12FE，LED 保持 0x12FE，数码管显示 0110。板级时钟与建工程方法见 [Workflow.md](../docs/Workflow.md)。
