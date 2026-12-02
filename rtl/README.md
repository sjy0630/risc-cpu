# RTL skeleton (Interface v2.2)

本目录仅包含 Verilog-2001 接口骨架，尚未实现逻辑、顶层实例化或接线。所有输出故意未驱动；编译成功不代表 CPU 可以运行，禁止把空壳的仿真结果视为 PASS。

- `include/riscv_defines.vh`：直接沿用 [Interface.md](../docs/Interface.md) 中的宏编码。
- `frontend/`：成员 A 的六个模块。
- `backend/`：成员 B 的五个模块。
- `core/`：成员 C 的 `cpu_top` 及四个段间寄存器（`if_id_reg`、`id_ex_reg`、`ex_mem_reg`、`mem_wb_reg`，均在 `pipe_regs.v`）。输出名沿用文档完整段前缀，输入使用 `in_<field>`（例如 `in_pc` → `if_id_pc`）。四段有效载荷分别为 129 / 254 / 183 / 173 bits，不包含 clk/reset/stall/flush。
- `soc/soc_top.v`：暂定板级端口，参数默认位宽仅为 Basys3 风格示例，尚未选定板卡；BRAM/MMIO 独立模块端口与容量、映射须 M0 确认后再建立。

所有模块采用 ANSI 端口声明、显式 wire、`default_nettype none`（文件末尾恢复 wire）；实现时如需 always 块驱动输出，由模块负责人将对应 output wire 改为 output reg，端口名称/方向/位宽不变。公共参数仅在编译/综合时决定。

## 编译检查（建议命令，未在本次提交运行）

从仓库根目录执行：

```bash
iverilog -g2005 -Wall -I rtl/include -s cpu_top -o /tmp/risc-cpu-skeleton.vvp $(find rtl -name '*.v' | sort)
````

也可在 Vivado 中将各 .v 加入 Design Sources 并设置 include 目录 `rtl/include`。编译只是语法检查；没有 Testbench 或 RTL 行为，不要运行功能回归。M0 完成后再确定编译/仿真脚本、riscv-tests 环境及板级工程。
