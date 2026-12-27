# Timing — 时序收敛记录与 50 MHz 时钟方案

<a id="uart-final"></a>

## 串口启动配置的最终结果

本次实现包含流水乘法器和 Radix-4 除法器。Basys3 的 100 MHz 板载时钟经 MMCM 产生 50 MHz 核心时钟，顶层为 `basys3_top`，启用完整前递、2 位分支预测、M 扩展和 CSR。

| LUT | FF | BRAM | DSP | WNS | WHS | TNS / THS |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 5,420 | 6,218 | 10 | 4 | +1.559 ns | +0.035 ns | 0 / 0 ns |

建立和保持检查各覆盖 18,615 个端点，均无违例。最差建立路径从 ID/EX 的源寄存器编号到 Boot ROM 的使能端，数据延迟 17.919 ns。时序结论限于已约束的内部路径。22 个输入和 28 个输出未设置外部延迟，DRC 中的 `DPOP-1` 和 `DPOP-2` 各有 4 条警告。

复现步骤见[串口版构建](LiveC.md#deploy)。[v1.5 实板记录](BoardResults.md#live-v15)覆盖装载和分区复用。下文按时间保留旧版本实现结果，其中[第 11 节](#timing-v12)对应 v1.2。

---

> 本文记录 [eb2abef](https://github.com/sjy0630/risc-cpu/commit/eb2abefdb1b890de7c24fd88a62b261cc15d5b63) 的 100 MHz 实现结果：默认配置达到 WNS **+0.406 ns**。
> **2026-12-20 更新**　接入双镜像排序程序后，100 MHz 直连 `soc_top` 不收敛（WNS **−3.867 ns**）。改用 50 MHz `basys3_top` 后 WNS 为 **+4.038 ns**，已生成位流，详见[第 8 节](#sort-timing)。串口系统的独立验收见[第 9 节](#system-timing)。
> 变更文件：[ex_stage.v](../rtl/ex_stage/ex_stage.v)、[cpu_top.v](../rtl/core/cpu_top.v)、[soc_top.v](../rtl/soc/soc_top.v)、[mmio.v](../rtl/soc/mmio.v)、[tb_mmio.v](../tb/soc/tb_mmio.v)。
> 约束：不增加流水级、不改变访存 1 拍时序契约、不改变程序行为。

## 1. 背景

本节采用访存优化前的直接基线。更早的 `bf93ef9` 结果见 [Architecture.md 4.1](Architecture.md#timing)。两次实现的端点数和关键路径不同。

| 指标 | 优化前 |
|---|---:|
| WNS | −3.320 ns |
| TNS | −610.729 ns |
| 建立时间违例端点 | 544 / 4848 |
| WHS | +0.074 ns |
| 最差路径逻辑级数 | 18 |
| 最差路径延迟 | 12.847 ns（逻辑 3.449 / 布线 9.398） |

最差路径：

```
u_cpu/u_id/u_id_ex/id_ex_rs2_reg[4]  →  u_dmem/mem_reg_3/ENARDEN
```

按 RTL 追踪同一条路径中的组合逻辑：

1. `rs2_fwd` / `rs1_fwd` 前递选择（`forwarding_unit` → `ex_stage` 中的 MUX）；
2. 通用 ALU 的操作数选择和操作码选择；
3. 通用 ALU 的 32 位加法器（`CARRY4` 进位链）；
4. `mem_stage` 的 `dmem_addr` 选择（`store_en ? mem_alu_result : ex_load_addr`）；
5. `soc_top` 的地址区域译码（`ram_hit` / `io_hit`，18~28 位比较）；
6. 译码结果门控 BRAM 的 `ENARDEN` 以及 MMIO 寄存器（`led_q`/`seg_q`）的 `CE`。

## 2. 根因

### 2.1 Load/Store 地址走了通用 ALU

`ex_stage.v` 中来自 ALU 的 `alu_result` 同时承担普通算术运算和访存地址计算：

```verilog
alu u_alu (
    .src_a(ex_alu_src_a ? ex_pc : rs1_fwd),   // ① 选 PC 还是 rs1
    .src_b(ex_alu_src_b ? ex_imm : rs2_fwd),  // ② 选立即数还是 rs2
    .alu_op(ex_alu_op), .alu_result(alu_result) // ③ 11 种运算 11 选 1
);
assign ex_load_addr = alu_result;
```

但译码器（[decoder.v](../rtl/id_stage/decoder.v)）对 Load/Store 是固定设置：

- 默认 `alu_op = ALU_ADD`、`alu_src_a = 0`、`alu_src_b = 0`；
- Load（`LB/LH/LW/LBU/LHU`）分支：`alu_src_b = 1`、`imm_type = IMM_I`；
- Store（`SB/SH/SW`）分支：`alu_src_b = 1`、`imm_type = IMM_S`。

也就是说访存地址永远是 `rs1_fwd + 符号扩展立即数`，与减法、乘法、移位等运算无关。让地址经过“选源 + 选操作码 + 选结果”的通用 ALU，白走了几级 MUX。

### 2.2 SoC 地址译码挂在了 BRAM 使能 / MMIO 写使能上

`soc_top.v` 原来的写法：

```verilog
wire ram_hit = (dmem_addr[31:ADDR_W+2] == 0);           // 18 位比较
wire io_hit  = (dmem_addr[31:4] == BASE[31:4]);         // 28 位比较

bram_sp u_dmem (.clk(clk), .en(dmem_en && ram_hit), ...);
mmio    u_mmio (.clk(clk), .rst_n(rst_n), .dmem_addr(dmem_addr),
                .dmem_en(dmem_en && io_hit), ...);
```

Load 的 `dmem_addr` 来自 EX 级组合逻辑（即上面的 ALU 输出），于是“ALU → 地址 → 区域比较 → 门控 → BRAM/MMIO 使能”全部串在同一个 10 ns 周期内。

关键观察：

- **Store 的地址已经是寄存器输出**：`mem_alu_result` 在 EX/MEM 寄存器里，可以直接用于写译码；
- **Load 的读源选择本来就打了一拍**：`soc_top` 中 `ram_read_q` / `io_read_q` 在地址有效的同一沿锁存；数据晚一拍回来，译码结果只需送到这两个寄存器，不必再去门控 BRAM 的使能。

## 3. 修改方案

### 3.1 Load/Store 专用地址加法器

在 `ex_stage.v` 中新增与通用 ALU 并行的专用加法器，并让 Load 地址和对齐检查改用它：

```diff
     alu u_alu (
         .src_a(ex_alu_src_a ? ex_pc : rs1_fwd),
         .src_b(ex_alu_src_b ? ex_imm : rs2_fwd),
         .alu_op(ex_alu_op), .alu_result(alu_result)
     );

+    // Load/Store 地址专用加法器 rs1_fwd + imm，与通用 ALU 并行。
+    // 地址不再经过 ALU 的源选择与操作码选择逻辑，缩短 EX -> DMEM/MMIO 的组合路径。
+    wire [31:0] lsu_addr_sum = rs1_fwd + ex_imm;
+
     lsu_addr_check u_addr_check (
-        .addr_low2(alu_result[1:0]), .mem_read(ex_mem_read), .mem_write(ex_mem_write),
+        .addr_low2(lsu_addr_sum[1:0]), .mem_read(ex_mem_read), .mem_write(ex_mem_write),
         .mem_width(ex_mem_width), .misaligned_err(addr_err)
     );
     ...
     assign ex_load_en = ex_fire && ex_mem_read;
-    assign ex_load_addr = alu_result;
+    assign ex_load_addr = lsu_addr_sum;
```

> `ex_result = ex_is_md ? md_result : alu_result;` 这一行保持原样，没有改动。
> 通用 ALU 仍保留全部 ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND/COPYB 功能，M 扩展的 `mul_div` 和分支目标计算也都不受影响。

### 3.2 读、写地址译码拆开

**`cpu_top.v`**：新增 `dmem_st_addr` 输出，直接取 EX/MEM 寄存器的 Store 地址。

```diff
     output wire [31:0] dmem_addr, // Load 时为 EX 字节地址，Store 时为 MEM 字节地址；RAM 包装器自行转换为字索引
+    output wire [31:0] dmem_st_addr, // Store 字节地址（EX/MEM 寄存器输出，供 SoC 写译码，不参与 Load 路径）
     output wire dmem_en, // 数据存储器/MMIO 总片选使能
     ...
     // 4. 调试接口。ECALL 在 EX 报告，普通指令在 WB 报告。
+    // Store 地址直接取自 EX/MEM 寄存器输出，SoC 的写译码与 EX 级地址加法器解耦。
+    assign dmem_st_addr = mem_alu_result;
+
     assign debug_wb_valid = wb_inst_retire;
```

**`soc_top.v`**：读译码（EX 级 `dmem_addr`）只用于打拍后的读数据源选择；写译码用寄存后的 `dmem_st_addr`；BRAM 的使能不再经过区域译码。

```diff
-    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata;
+    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_st_addr, dmem_wdata, dmem_rdata;
     ...
-        .dmem_addr(dmem_addr), .dmem_en(dmem_en), .dmem_re(dmem_re),
+        .dmem_addr(dmem_addr), .dmem_st_addr(dmem_st_addr),
+        .dmem_en(dmem_en), .dmem_re(dmem_re),
     ...
     localparam integer ADDR_W = 12;      // DMEM 4096 字
     localparam integer IMEM_AW = 11;     // IMEM 2048 字
+    localparam [27:0] MMIO_BASE_HI = 28'h400_0000; // 0x4000_0000 >> 4
     ...
-    wire ram_hit = (dmem_addr[31:ADDR_W+2] == 0);
-    wire io_hit;
+    // 读译码来自 EX 级地址（dmem_addr）；写译码来自 EX/MEM 寄存器输出的 Store 地址
+    // （dmem_st_addr）。这样地址区域比较不会落在 BRAM 使能 / MMIO 写使能的组合路径上。
+    wire ram_hit_rd = (dmem_addr[31:ADDR_W+2] == 0);
+    wire io_hit_rd  = (dmem_addr[31:4] == MMIO_BASE_HI);
+    wire ram_hit_st = (dmem_st_addr[31:ADDR_W+2] == 0);
     wire [31:0] ram_data, io_data;
     wire [15:0] seg_val;

+    // BRAM 读使能只接 dmem_en；写使能由寄存后的 Store 地址译码门控，MMIO 写不会误写 BRAM。
     bram_sp #(.ADDR_W(ADDR_W)) u_dmem (
-        .clk(clk), .en(dmem_en && ram_hit), .we(dmem_we),
+        .clk(clk), .en(dmem_en), .we(dmem_we & {4{ram_hit_st}}),
         .addr(dmem_addr), .wdata(dmem_wdata), .rdata(ram_data)
     );

     mmio #(.DEBOUNCE_MAX(CLK_HZ / 100)) u_mmio (
-        .clk(clk), .rst_n(rst_n), .dmem_addr(dmem_addr),
-        .dmem_en(dmem_en && io_hit), .dmem_re(dmem_re),
+        .clk(clk), .rst_n(rst_n), .dmem_addr(dmem_addr), .wr_addr(dmem_st_addr),
+        .dmem_en(dmem_en), .dmem_re(dmem_re),
         .dmem_we(dmem_we), .dmem_wdata(dmem_wdata), .dmem_rdata(io_data),
-        .hit(io_hit), .sw(sw), .btn(btn), .led(led), .seg_val(seg_val)
+        .hit(), .sw(sw), .btn(btn), .led(led), .seg_val(seg_val)
     );

     always @(posedge clk) begin
         ...
         end else if (dmem_re) begin
-            ram_read_q <= ram_hit;
-            io_read_q <= io_hit;
+            ram_read_q <= ram_hit_rd;
+            io_read_q <= io_hit_rd;
         end
     end
```

**`mmio.v`**：新增写译码地址 `wr_addr`，写路径用寄存后的 Store 地址，读数据选择仍用 `dmem_addr`。

```diff
-    input  wire [31:0] dmem_addr,
+    input  wire [31:0] dmem_addr,     // 读选择地址（EX 级 Load 地址）
+    input  wire [31:0] wr_addr,       // 写译码地址（EX/MEM 寄存的 Store 地址）
     ...
-    // 地址译码
-    wire hit_w = (dmem_addr[31:4] == BASE[31:4]);
-    wire [1:0] sel = dmem_addr[3:2];
+    // 写译码只用已寄存的 Store 地址（wr_addr），读数据选择用 EX 级地址（dmem_addr）。
+    // 这样 EX 地址不再进入 MMIO 写使能/CE 的组合路径。
+    wire hit_w = (wr_addr[31:4] == BASE[31:4]);
+    wire [1:0] sel_wr = wr_addr[3:2];
+    wire [1:0] sel_rd = dmem_addr[3:2];
     assign hit = hit_w;
     ...
         end else if (hit_w && dmem_en && (|dmem_we)) begin
-            case (sel)
+            case (sel_wr)
     ...
     always @(*) begin
-        case(sel)
+        case(sel_rd)
```

**`tb_mmio.v`**：实例化补上新端口；`wr_addr` 与 `dmem_addr` 接同一测试地址，原用例行为不变。

```diff
         .dmem_addr  (s_addr),
+        .wr_addr    (s_addr),
         .dmem_en    (s_en),
```

### 3.3 接口变化

| 模块 | 端口 | 方向 | 说明 |
|---|---|---|---|
| `cpu_top` | `dmem_st_addr[31:0]` | 输出（新增） | Store 字节地址，取自 EX/MEM 寄存器 `mem_alu_result` |
| `mmio` | `wr_addr[31:0]` | 输入（新增） | 写译码地址（EX/MEM 寄存的 Store 地址） |
| `mmio` | `hit` | 输出（语义变） | 现在表示 `wr_addr` 的命中；`soc_top` 中不再使用 |

> 两个新端口和 `hit` 的语义见 [Interface.md](Interface.md) `6.2 / `6.3。

## 4. 等价性说明

| 行为 | 改前 | 改后 | 为什么等价 |
|---|---|---|---|
| Load 地址 / 对齐检查 | `alu_result` = `rs1+imm` | `lsu_addr_sum` = `rs1+imm` | Load 的 `alu_op` 固定为 `ALU_ADD`，两加法器结果逐位相同 |
| Store 地址（EX/MEM 的 `mem_alu_result`） | `alu_result` | 未变，仍是 `alu_result` | 不改 |
| MMIO 读 | `dmem_en && io_hit` 时更新读数据寄存器 | `dmem_en && dmem_re` 时更新；SoC 用打拍后的 `io_read_q` 选源 | 非 MMIO 读时 `io_read_q` 为 0，结果被忽略；MMIO 读仍是 1 拍延迟 |
| MMIO 写 | 按 `dmem_addr[31:4]` 译码 | 按 `wr_addr`（Store 地址）译码 | 写周期中 `dmem_addr` 本来就等于 `mem_alu_result`，两者同值 |
| BRAM 写 | 直接写 `dmem_we` | `dmem_we & {4{ram_hit_st}}` | 写 MMIO 时 Store 地址高位非零，本来就不应写 BRAM；写 RAM 时两者一致 |
| BRAM 读 / 未映射地址读零 | `en = dmem_en && ram_hit` | `en = dmem_en`，由 `ram_read_q` 选源为 0 | 多读一次 RAM 无状态副作用；最终返回仍由寄存的读源决定 |
| 读数据延迟 | 地址 T 拍、数据 T+1 拍 | 不变 | `ram_read_q` / `io_read_q` 仍与数据同拍锁存 |
| 流水线级数 / 指令行为 | — | 不变 | 只重组组合逻辑和模块间连线 |

## 5. 验证

### 5.1 仿真

在临时目录用 `xvlog -d BATCH_SIM` + `xelab` + `xsim` 重跑全部 13 个测试台，全部 `TB PASS`：

```
tb_hazard_fwd PASS   tb_pipe_regs PASS   tb_top PASS
tb_alu PASS          tb_branch_resolve PASS   tb_mul_div PASS
tb_if PASS           tb_lsu_align PASS
tb_bram PASS         tb_mmio PASS        tb_seg_scan PASS
tb_soc PASS          tb_csr_file PASS
```

`tb_top` 同时覆盖前递/停顿、分支恢复、访存、M 扩展与基本 CSR/异常四种配置；`tb_soc` 验证 SoC 级默认程序、RAM/MMIO 读源选择与板级复位。

### 5.2 综合与实现

工具：Vivado 2019.1，器件 `xc7a35tcpg236-1`；顶层 `soc_top`；约束使用现有 [basys3.xdc](../fpga/constraints/basys3.xdc)（`clk` 10 ns）；配置 `ENABLE_FORWARDING=1, BPU_MODE=0, ENABLE_M=0, ENABLE_CSR=0`。流程：`synth_design → read_xdc → opt_design → place_design → route_design`。

| 指标 | 优化前 | 优化后 |
|---|---:|---:|
| WNS | −3.320 ns | **+0.406 ns** |
| TNS | −610.729 ns | 0 |
| 违例端点 / 总端点 | 544 / 4848 | 0 / 4838 |
| WHS | +0.074 ns | +0.096 ns |
| 最差路径逻辑级数 | 18 | 9 |
| 最差路径延迟 | 12.847 ns | 9.631 ns（逻辑 2.353 / 布线 7.278） |
| LUT as Logic | — | 1575 |
| 寄存器（FF） | — | 1749 |
| Block RAM Tile | — | 5.5 |
| DSP | — | 0 |

优化后的最差路径变为通用 ALU 路径：

```
u_cpu/u_mem/u_mem_wb/mem_wb_rd_reg[4]  →  u_cpu/u_ex/u_ex_mem/ex_mem_alu_result_reg[7]
```

> 布局布线结果对实现过程敏感，重复运行 WNS 可能有 ±0.1~0.2 ns 浮动；
> 50 MHz 的 `basys3_top` 配置（周期 20 ns）余量更大，不受本次约束影响。

## 6. 复现

1. 在 Vivado 2019.1 中打开/重建工程（顶层 `soc_top`，约束 `fpga/constraints/basys3.xdc`）；
2. 重新跑综合与实现；
3. 在 Tcl Console 执行：

```tcl
report_timing_summary -max_paths 10
report_timing -delay_type max -max_paths 20 -nworst 1
report_utilization
```

或直接看 `soc_top_timing_summary_routed.rpt` 中的 `Design Timing Summary`，以实际报告为准。

## 7. 后续可选项

- 当前余量 +0.406 ns 够用但不宽；如需进一步余量，可将前递选择信号提前到 ID 级计算并寄存进 ID/EX（需修改 `id_ex_reg`/`forwarding_unit` 接口并回归整核），或在实现时使用 `Performance_Explore` / `Performance_ExtraTimingOpt` 等 directive。
- 本次选择不改流水级数和访存时序契约，以保证与既有测试和程序行为完全兼容。

<a id="sort-timing"></a>

## 8. 双镜像后的 100 MHz 现状与 50 MHz 方案

> 更新日期：2026-12-20。适用版本：`4e4434b`（PR #4 合并后的双镜像 / 自定义程序版本），对应板级镜像由 `tests/c/sort_demo.c` + `tests/asm/start.S` 生成到 `build/program/`。

### 8.1 现状：100 MHz 直连 `soc_top` 不收敛

PR #4 接入双镜像（`build/program/imem.hex` / `dmem.hex`，工程定义 `CUSTOM_PROGRAM`）后，用 `soc_top`（`clk` 10 ns，100 MHz 直连）重新综合/实现，结果如下：

| 指标 | 值 |
|---|---:|
| WNS | **−3.867 ns** |
| TNS | −1280.880 ns |
| 违例端点 / 总端点 | 507 / 4874 |
| WHS | +0.053 ns |
| DRC 违例 | 0 |

最差路径：

```
u_cpu/u_mem/u_mem_wb/mem_wb_rd_reg[3]/C  →  u_imem/rdata_reg_0/ADDRARDADDR[9]
```

即 WB 阶段寄存器 → 写回旁路 / 前递 → 分支比较与重定向 → 取指地址（`u_imem` ROM 地址）。两次本地实现（12/19 备份工程 `build/vivado_bak_20261209`、`build/vivado_bak_20261219`）结果一致。

> **与第 5.2 节的区别**　该节的 WNS **+0.406 ns** 是 `eb2abef` 的默认配置（单镜像 `tests/mem/prog.hex`，`ENABLE_FORWARDING=1, BPU_MODE=0, ENABLE_M=0, ENABLE_CSR=0`）结果，仍作为访存优化本身的记录保留。双镜像 / 自定义程序把 IMEM 换成 `rom_sp` 并改变了网表与布局布线结果，**100 MHz 的 +0.406 ns 结论不能直接沿用到当前双镜像版本**。

### 8.2 计划：后续统一采用 50 MHz（`basys3_top`）

- 板级顶层改用 `basys3_top`：板载 100 MHz 输入经 `MMCME2_BASE`（`CLKFBOUT_MULT_F=10`、`CLKOUT0_DIVIDE_F=20`）分频得到 **50 MHz**（周期 20 ns）作为 `soc_top` 的系统时钟；`create_project.tcl` 中通过 `set use_basys3_50mhz 1` 选择该顶层。
- 双镜像 + `sort_demo` 程序在该 50 MHz 配置下的实现结果（12/20，Vivado 2019.1，`xc7a35tcpg236-1`）：

| 指标 | 值 |
|---|---:|
| WNS / TNS | **+4.038 ns / 0** |
| 违例端点 / 总端点 | 0 / 4874 |
| WHS | +0.049 ns |
| DRC 违例 | 0 |
| LUT / FF / BRAM / DSP | 1869 / 1767 / 6 / 0 |

- 已生成 bitstream：`build/vivado/risc_cpu.runs/impl_1/basys3_top.bit`（实板验证待记录）。
- 后续工作统一以 **50 MHz `basys3_top`** 为时序基线。每次改动 RTL、约束或固化在位流内的镜像后重新实现并检查建立、保持裕量。
- 100 MHz 直连 `soc_top` 的违例作为已知问题保留，不阻塞交付。如以后需要回到 100 MHz，可针对 `mem_wb_rd → 分支重定向 → imem_addr` 路径优化（例如在重定向/取指地址处增加寄存级并修改取指时序契约，或进一步拆分组合逻辑），需另行评审并重新回归。

### 8.3 2026-12-23 性能验证：BPU 0 与 BPU 2（bench_mix，50 MHz）

为回答“分支预测能带来多少收益、代价多大”，用同一份 `bench_mix` 镜像、同一 50 MHz `basys3_top` 配置，
分别实现 `BPU_MODE=0` 与 `BPU_MODE=2`（Vivado 2019.1，`xc7a35tcpg236-1`，单次实现）：

| 配置 | LUT | FF | BRAM | DSP | WNS | TNS | WHS | THS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline（BPU=0） | 1858 | 1768 | 6 | 0 | +4.800 ns | 0 | +0.043 ns | 0 |
| Optimized（BPU=2） | 3747 | 5648 | 6 | 0 | +2.362 ns | 0 | +0.073 ns | 0 |

两版均满足 50 MHz 时序并已生成 bitstream；BPU=2 的 LUT 约翻倍、FF 约增至 3.2 倍，
WNS 余量下降约 2.4 ns。详细统计、方法与完整指令回归（XSim，60 pass / 2 skip）见
[Performance.md `5.1、`6](Performance.md)。本节与 `8.2 的历史结果（不同镜像）不可直接混用。

> 本节数据对应 2026-12-23 的性能快照（bench_mix）；当前 main 已合并 TinyOS/UART 等提交，
> 若要把这些数字作为当前版本结论，应在当前 RTL 上重新跑性能基准与实现。

<a id="system-timing"></a>

## 9. 课程版 UART 与协作式系统的独立验收（2026-12-23 已测）

[实测记录与复现](BoardResults.md)对应 50 MHz 的 `basys3_top`，启用 CSR 和 UART，关闭 M 和动态预测。Vivado 2019.1 布线后 WNS +1.443 ns、WHS +0.032 ns，6273 个建立和保持端点均无违例，DRC 为 0。最差建立路径由 ID/EX 的 CSR 地址到应用 IMEM 使能，数据路径 18.041 ns，其中逻辑 4.690 ns、布线 13.351 ns。内部无未约束最大延迟端点。22 个输入和 28 个输出未设置同步 I/O 延迟，覆盖范围见实测记录。

第 8 节的结果仅适用于排序程序。开启 CSR、增加 Boot 取指选择、IMEM 写窗口和 UART 后，必须重新实现。仅通过 UART 换装内核和任务时无需重建位流，仍需重测软件行为与性能。

- 记录提交号、Vivado 版本、器件、[建工程选项](Workflow.md#system-project)、两份 Boot 初始化文件和位流标识。在布线后设计中用 `report_clocks` 核对 100 MHz 输入和 50 MHz 系统时钟，检查生成时钟约束与 MMCM 锁定后的复位释放。
- 用 `check_timing`、`report_cdc` 和 XDC 检查时钟覆盖及异步输入同步链。RX 首级同步器的异步路径单独核对，后级同步器以及计数、FIFO、MMIO 逻辑仍须进行同步时序分析。UART 位周期用时钟使能生成。
- 归档 `report_timing_summary`、`report_utilization` 和 `report_drc`。通过条件为 WNS、WHS 均非负，TNS、THS 均为零，无未解释的未约束路径或 DRC 违例。记录最差路径起终点、逻辑与布线延迟，重点检查取指选择、数据读复用和 CSR 重定向。
- 按[验证方法](SystemValidation.md)记录 LUT、FF、BRAM、DSP、时序及实板日志。若比较资源增量，需使用相同器件、工具版本和实现设置。时序通过与串口持续收包通过分别验收。

<a id="live-timing"></a>

## 10. TinyOS Live 的布线结果与资源对照

两次实现均为 Basys3、XC7A35T、Vivado 2019.1、50 MHz。课程版见[第 9 节](#system-timing)，Live 数据取自[配套 Vivado 报告摘录](evidence/live-implementation.txt)。下表反映两套完整设计的差异。

| 指标 | 课程版 | TinyOS Live | 变化 |
| --- | ---: | ---: | ---: |
| 系统指令 RAM | 8 KiB | 16 KiB | +8 KiB |
| 运行时独立指令 RAM | 0 | 4 KiB | +4 KiB |
| 数据 RAM | 16 KiB | 16 KiB | 0 |
| Slice LUT | 2558 | 2590 | +32 |
| Slice Register | 2198 | 2201 | +3 |
| Block RAM Tile | 7 | 10 | +3 |
| DSP | 0 | 0 | 0 |
| WNS | +1.443 ns | +1.642 ns | +0.199 ns |
| WHS | +0.032 ns | +0.035 ns | +0.003 ns |
| TNS / THS | 0 / 0 | 0 / 0 | 0 / 0 |

Live 版最差建立路径从 EX/MEM 的 `ex_mem_rd_reg[1]` 到 Boot ROM 的使能端，数据路径延迟 17.829 ns，逻辑 4.142 ns，布线 13.687 ns。建立与保持各检查 6,392 个端点，违例均为 0，布线后 DRC 违规数为 0。新旧最差路径不同，裕量差值不代表程序吞吐率提高。

`check_timing` 报告 0 个缺少时钟的寄存器或锁存器引脚，0 个未约束最大延迟的引脚。另有 22 个输入与 28 个输出没有设置 I/O 延迟。上述结果描述已约束的时序路径，外部接口的功能通过[串口引脚仿真和实板验收](LiveC.md#results)单独验证。

<a id="timing-v12"></a>

## 11. TinyOS Live v1.2 重新布线 · 2026-12-26

Vivado 2019.1，`xc7a35tcpg236-1`，`basys3_top`，`UART_BOOT`。由 `build_uart.tcl` 生成工程、综合、布线及位流，50 MHz，`ENABLE_FORWARDING=1`、`BPU_MODE=2`、`ENABLE_M=1`、`ENABLE_CSR=1`。见[参数与报告摘录](evidence/shell-v12-implementation.txt)及[同一位流的实板结果](BoardResults.md#live-v12)。

| LUT | FF | BRAM | DSP | WNS | WHS | TNS / THS | WPWS |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 5,290 | 6,280 | 10 | 8 | +0.897 ns | +0.011 ns | 0 / 0 ns | +3.000 ns |

建立和保持各检查 18,922 个端点，均无违例。最差建立路径从 `mem_wb_rd_reg[4]` 到 Boot ROM 使能端，延迟 18.596 ns。无缺时钟寄存器或未约束内部最大延迟端点。22 个输入、28 个输出未指定 I/O 延迟，外部接口须结合实板测试判断。DRC 无错误，18 条 DSP 流水线警告为 DPIP-1 两条、DPOP-1 和 DPOP-2 各八条。
