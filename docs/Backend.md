# Backend — 成员 B 模块实现与验证（Interface v2.3）

> 当前实现包含流水乘法、Radix-4 除法和 Zicsr。端口和时序见 [Interface.md](Interface.md) 第 2.3 节与第 4 节。当前串口版的实现数据见[时序与资源](Timing.md#uart-final)。

## 1. 交付清单

| 文件 | 模块 | 阶段 | 单元测试 |
|---|---|---|---|
| `rtl/ex_stage/alu.v` | `alu` | P0 | `tb/ex_stage/tb_alu.v` |
| `rtl/ex_stage/branch_resolve.v` | `branch_resolve` | P0 | `tb/ex_stage/tb_branch_resolve.v` |
| `rtl/ex_stage/mul_div.v` | `mul_div` | P1 | `tb/ex_stage/tb_mul_div.v` |
| `rtl/mem_stage/lsu_align.v` | `lsu_addr_check` + `lsu_align` | P0 | `tb/mem_stage/tb_lsu_align.v` |
| `rtl/system/csr_file.v` | `csr_file` | P2 | `tb/system/tb_csr_file.v` |

## 2. 设计要点

### 2.1 `alu`（纯组合）

- 覆盖 `ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND` 与 `COPYB`（`LUI` 直接透传 B 端立即数）。
- 移位量固定取 `src_b[4:0]`，符合 RV32I 对 32 位操作数的定义；`ALU_SRA` 使用 `$signed(...) >>>`。
- `SLT/SLTU` 分别做有符号/无符号比较，结果为 0 或 1；未知编码输出 0（译码器已判非法，不写回）。
- 条件分支比较不在 ALU 内完成，与 `branch_resolve` 解耦。

### 2.2 `branch_resolve`（纯组合）

- 6 种条件分支（`BEQ/BNE/BLT/BGE/BLTU/BGEU`），保留编码 `010/011` 按不跳处理。
- 目标地址：分支与 `JAL` 为 `ex_pc + ex_imm`；`JALR` 为 `(ex_rs1_fwd + ex_imm) & ~32'h1`（清 bit 0）。
- `ex_actual_taken`、`ex_actual_target`、`ex_target_misaligned` **只由 `ex_valid` 门控**，不依赖 `ex_fire`，
  避免与顶层 `ex_stop` 形成组合环；`ex_bpu_update_en`、`ex_redirect_en`、`ex_redirect_pc` 由 `ex_fire` 门控。
- 未跳转的条件分支仍输出 `PC + imm` 作为候选目标，供 BPU 更新使用；真实下一 PC 取
  `taken ? target : ex_pc_plus4`，与 `ex_pred_next_pc` 比较产生重定向。
- `ECALL`/`MRET` 分别重定向到 `csr_mtvec`/`csr_mepc`，且无论预测是否命中都会重定向。
- 对齐检查：任何实际跳转的目标 `addr[1:0] != 0` 即拉高 `ex_target_misaligned`（IALIGN=32）。

### 2.3 `mul_div`（流水乘法与 Radix-4 除法）

- 四种乘法在 EX 选择符号或零扩展，共用 MEM 中的一个 33×33 有符号乘法器。`mul_valid` 与 EX/MEM 对齐，乘积选出对应的 32 位进入 MEM/WB。独立乘法可逐拍发射。
- 除法状态机走 `S_IDLE → S_DIV → S_DONE → S_IDLE`。启动时计算幅值、结果符号和 3 倍除数。每拍并行试减 1、2、3 倍除数，产生两位商。每个前导零字节省去 4 拍迭代。
- 除数幅值为 0、1 或被除数幅值更小时，状态从 `S_IDLE` 直接转到 `S_DONE`。结果符号在交付拍修正。详见[架构说明第 3.3 节的周期表](Architecture.md)。

| 操作 | `b == 0` | `a = -2^31, b = -1` | 其他 |
|---|---|---|---|
| `DIV` | `0xFFFF_FFFF`（-1） | `0x8000_0000` | 向零截断 |
| `DIVU` | `0xFFFF_FFFF` | — | 无符号商 |
| `REM` | `a` | `0` | 余数符号随被除数 |
| `REMU` | `a` | — | 无符号余数 |

同步复位清除 `mul_valid` 并取消除法。`div_busy` 仅在迭代时拉高。`div_done` 在交付拍拉高一次，此时不接受新请求。

### 2.4 `lsu_align`

- `lsu_addr_check`（EX）：`funct3[1:0]` 为 `00/01/10` 时分别按字节/半字/字检查，半字要求 `addr[0]==0`、
  字要求 `addr[1:0]==00`；仅在 `mem_read | mem_write` 时输出错误。
- `lsu_align`（MEM）：`SB/SH/SW` 生成 4 位字节写掩码并把写数据左移 `8*addr[1:0]`，非 Store 时掩码与数据均为 0；
  `LB/LH/LW/LBU/LHU` 从整字中截取对应字节车道并完成符号/零扩展，非法宽度输出 0。
- 最终 `dmem_re`/`dmem_we` 的停机与有效性门控分别由 `ex_stage` 与 `mem_stage` 完成（Interface §6.1/§6.2）。

### 2.5 `csr_file`

- 实现 CSR：`mstatus(0x300)`、`mtvec(0x305)`、`mepc(0x341)`、`mcause(0x342)`、`mhartid(0xF14)`、
  `mcycle/mcycleh(0xB00/0xB80)`、`minstret/minstreth(0xB02/0xB82)`。
- 读写语义：`CSRRW` 直接写；`CSRRS` 置位；`CSRRC` 清零；`csr_re_mask == 0` 时读回 0；
  `csr_we_mask == 0` 时只读不写。写只读 CSR（`mhartid`）或访问未实现地址时 `csr_access_err` 拉高，
  该信号只由 `ex_valid` 门控，不依赖 `ex_fire`。
- `mstatus`：只实现 `MIE[3]`、`MPIE[7]`、`MPP[12:11]`（固定 `2'b11`）；其余位写入被屏蔽，读回 0；
  复位值 `0x0000_1800`。
- `mtvec`/`mepc` 低两位恒 0（4 字节对齐）；`mtvec` 按 Direct 模式处理（写入的 MODE 被忽略并强制为 0）。
- `ECALL`（`ex_fire && is_ecall`）：`mepc <= ex_pc`、`mcause <= 11`、`MPIE <= MIE`、`MIE <= 0`；
  `MRET`：`MIE <= MPIE`、`MPIE <= 1`，跳转目标由 `branch_resolve` 读取 `mepc_out`。
- 计数器：`mcycle` 每个运行周期 +1（64 位，含进位）；`minstret` 在 `wb_inst_retire` 时 +1；
  `halt` 冻结两者；软件写对应 CSR 时写入优先。

## 3. 与顶层 / 其他成员的接口约定

1. **EX 控制**。乘法在 `ex_fire && ex_is_mul && !flush_mem` 时发射。除法从启动到迭代结束保持 `ex_md_wait = ex_valid && ex_is_div && !div_done`。交付时把 `div_result` 锁入 EX/MEM。
2. **防组合环**：`ex_actual_taken/target/misaligned` 与 `csr_access_err` 不得再与 `ex_stop`/`ex_fire` 组合；
   顶层只用 `ex_valid` 门控它们。
3. **CSR 掩码由 `ex_stage` 计算**：`csr_re_mask = !(csr_op == CSR_RW && rd == 0)`；
   `csr_we_mask = (csr_op == CSR_RW) || ((csr_op == CSR_RS || csr_op == CSR_RC) && csr_operand != 0)`，
   其中 `csr_operand` 表示 5 位 `rs1` 编号或 `uimm`。写入值另取 `rs1_fwd` 或零扩展的 `uimm`。
4. **LSU**：EX 用 `lsu_addr_check` 的 `misaligned_err` 生成 `STOP_LALIGN/STOP_SALIGN`；
   MEM 的 `dmem_we` 必须再与 `mem_valid && !stop && !halt` 相与，Load 的 `dmem_re` 与 `ex_fire && mem_read` 相与。
5. **系统指令串行化**：`hazard_unit` 负责在 EX/MEM/WB 中存在系统指令时冻结年轻指令；
   `csr_file` 只在 `ex_fire` 时单次更新，`ECALL` 的 EX/MEM 气泡由 `flush_mem` 产生。
6. **参数**：`ENABLE_M` / `ENABLE_CSR` 控制 `decoder` 合法性判定和 `ex_stage` 的条件例化。

## 4. 单元测试与结果

以下为 Verilator 5.054 的回归结果。Icarus Verilog 12.0 也通过了这五个测试台。两种仿真器的随机输入序列不同，逐拍检查总数可能不同。

| Testbench | 主要覆盖 | 检查数 | 结果 |
|---|---|---:|---|
| `tb_alu` | 11 种运算、回绕、移位量截断、有/无符号比较、非法编码 | 31 | PASS |
| `tb_branch_resolve` | 6 种分支跳/不跳、负偏移、JAL/JALR、bit0 清零、对齐错误、ECALL/MRET、预测命中/失误、`ex_fire` 隔离 | 27 | PASS |
| `tb_lsu_align` | 字节/半字/字对齐检查、4 种 byte lane、SB/SH/SW 掩码与移位、LB/LH/LW/LBU/LHU 扩展 | 40 | PASS |
| `tb_mul_div` | 8 条 M 指令、连续乘法、除零和溢出、幅值边界、3D 位宽、握手周期、忙时忽略、运算中复位、每指令 40 组随机对拍 | 3325 | PASS |
| `tb_csr_file` | 复位值、读写/置位/清零、读屏蔽、只读与非法 CSR、`csr_access_err` 门控、ECALL/MRET、计数器写入优先/进位/halt 冻结 | 88 | PASS |

合计 **3511** 项检查，全部通过。

### 4.1 对应 Development.md 测试计划的 B 侧条目

| Development.md §4 条目 | 本侧覆盖情况 |
|---|---|
| ALU / Branch：有/无符号比较、算术右移、JAL/JALR、目标非对齐检测 | `tb_alu`、`tb_branch_resolve` 全覆盖；错误路径 Store 屏蔽由顶层 `ex_stop` 负责 |
| M 扩展：`MULH`/`MULHSU`/`MULHU`、正负数除余、除零与 `-2^31/-1` 溢出、连续 M 指令、复位中断 | `tb_mul_div` 核对结果和握手，`tb_mul_pipeline` 核对退休间隔和前递 |
| LSU：四种 byte lane、符号/零扩展、`SB/SH/SW` 写掩码、自然对齐错误 | `tb_lsu_align` 全覆盖；读写互斥断言属 `cpu_top`/BRAM 集成项 |
| CSR / Stop：CSR 旧值与读写掩码、非法 CSR、`ECALL` 不退休、`MRET` 返回、计数器写优先 | `tb_csr_file` 覆盖 CSR 侧；"不退休/年轻指令无副作用/EBREAK 停机"由顶层 `stop_pending` 与 `hazard_unit` 完成 |

复现命令（仓库根目录）：

```bash
xvlog -i rtl/include rtl/ex_stage/alu.v rtl/ex_stage/branch_resolve.v \
      rtl/mem_stage/lsu_align.v rtl/ex_stage/mul_div.v rtl/system/csr_file.v \
      tb/ex_stage/tb_alu.v tb/ex_stage/tb_branch_resolve.v tb/mem_stage/tb_lsu_align.v tb/ex_stage/tb_mul_div.v tb/system/tb_csr_file.v

xelab tb_alu -debug typical -s sim_tb_alu && xsim sim_tb_alu -R
xelab tb_branch_resolve -debug typical -s sim_tb_branch_resolve && xsim sim_tb_branch_resolve -R
xelab tb_lsu_align -debug typical -s sim_tb_lsu_align && xsim sim_tb_lsu_align -R
xelab tb_mul_div -debug typical -s sim_tb_mul_div && xsim sim_tb_mul_div -R
xelab tb_csr_file -debug typical -s sim_tb_csr_file && xsim sim_tb_csr_file -R
```

### 4.2 `count_primes` 整核周期对照

用 GCC 14.2 和 `scripts/build_system.py` 分别编译 `ded07d4` 与本版 TinyOS。测试台打开前递、M、CSR 和 BPU=2，从复位释放计到 `EBREAK` 停机。仅在测试镜像中把入口换成设置栈、装入上限、调用 `count_primes` 和停机的五条指令，并将 `yield` 入口改为 `ret`。表中不含系统调度及串口开销，正式镜像保留每 16 次试除让出 CPU 的行为。

| 上限 | 素数个数 | 原软件求余（拍） | `REMU` 与原除法器（拍） | `REMU` 与 Radix-4 提前结束（拍） |
|---:|---:|---:|---:|---:|
| 1,000 | 168 | 152,488 | 102,730 | 44,898 |
| 10,000 | 1,229 | 4,401,495 | 2,397,613 | 1,053,213 |

后两列使用完全相同的机器码。上限为 10,000 时均退休 531,508 条指令，除法等待从 1,846,614 拍降至 502,214 拍。完整系统另用 `python scripts/test_system.py --bad-crc` 验证前后台 `prime 1000` 均得到 168。

## 5. 里程碑检查项

- [x] M0：确认执行/访存/握手/CSR 语义，接口未改动。
- [x] M1：ALU、Branch、LSU 实现并通过单元测试。
- [x] M3（提前）：M 扩展实现，含高位乘积、除零、溢出与有符号边界。
- [x] M4（提前）：CSR/Zicsr 最小机器模式、`ECALL`/`MRET` 与计数器。
- [x] `tb_top` 已覆盖整核 M 等待、ECALL 冲刷及错误路径 Store 屏蔽。
- [x] [串口启动配置的布局布线结果](Timing.md#uart-final)显示，接入流水乘法器和 Radix-4 除法器后，整机使用 5,420 个 LUT、6,218 个 FF、10 个 BRAM 和 4 个 DSP。50 MHz 下，已约束的内部路径 WNS 为 +1.559 ns，WHS 为 +0.035 ns。
- [x] 适配后的 `riscv-tests` 回归通过 RV32I 41 项和 RV32M 8 项。跳过 `fence_i` 和 `ma_data`。

## 6. 已知限制与后续

- 除法与取余仍独占 EX，最坏占用 18 拍。
- 串口版尚有 22 个输入和 28 个输出未设置外部延迟，内部时序结果不涵盖这些外部接口。
- `csr_file` 仅覆盖 Interface §2.4 的最小清单，不包含中断、`mtval`、`mscratch`、特权级切换与
  `mstatus` 其余字段；`mstatus.MPP` 固定为 M。
- `mtvec` 写入按 WARL 处理：忽略 MODE 并强制 Direct/4 字节对齐，不产生非法访问错误。
- 随机对拍使用行为级参考模型（Verilog 有符号运算），尚未接入 Spike DiffTest。
