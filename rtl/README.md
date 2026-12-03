# RTL 代码骨架（Interface v2.3）

本目录包含符合 Verilog-2001 标准的模块接口骨架，目前主要定义端口与公共宏（板级复位与小数点已有最小逻辑），尚未实现 CPU 内部逻辑与顶层连线，用于 M0 阶段接口评审与语法检查。

- `include/riscv_defines.vh`：公共宏编码，与 [docs/Interface.md](../docs/Interface.md) 保持一致。
- `frontend/`：成员 A 负责的取指、译码、寄存器堆与流水线控制模块（6 个）。
- `backend/`：成员 B 负责的 ALU、分支结算、乘除、访存对齐及 CSR 模块（5 个文件，其中 `lsu_align.v` 含 EX 对齐检查与 MEM 字节对齐两个独立模块）。
- `core/`：成员 C 负责的 `cpu_top` 与四组段间寄存器（`if_id_reg`、`id_ex_reg`、`ex_mem_reg`、`mem_wb_reg`，均位于 `pipe_regs.v`）。四段有效载荷依次为 129 / 254 / 183 / 173 bits，输入统一采用 `in_<field>` 前缀，输出保留完整段前缀。
- `soc/soc_top.v`：Basys3 板级顶层空壳（端口与 XDC 对齐，BRAM/MMIO 子模块待 M0 确认）。

**编码约定**：所有模块采用 ANSI 端口声明、显式 `wire` 以及 `` `default_nettype none ``（文件尾恢复 `wire`）。后续实现时若需在 `always` 块中驱动输出，由模块负责人将对应 `output wire` 改为 `output reg`，保持端口名称、方向与位宽不变。

## 语法检查

Vivado 工程由 [创建脚本](../fpga/scripts/create_project.tcl) 生成，操作见 [协作指南](../docs/Workflow.md)。

在仓库根目录执行（或在 Vivado 中将 `rtl/` 下文件加入 Design Sources 并设置 include 目录 `rtl/include`）：

```bash
iverilog -g2005 -Wall -I rtl/include -s cpu_top -o /tmp/risc-cpu-skeleton.vvp $(find rtl -name '*.v' | sort)
```
