# 测试台索引

目录与 [rtl](../rtl/README.md) 的模块归属对应。先看 [tb_top](core/tb_top.v) 里的指令和预期结果，再按故障所在的流水级找模块测试。测试文件与顶层模块同名，代码和镜像分开存放。

| 目录 | 测试台 | 主要检查 |
|---|---|---|
| [if_stage](if_stage) | [tb_if](if_stage/tb_if.v) | PC 和同步 BRAM 对齐、停顿、重定向、BTB 冲突与 BHT 饱和 |
| [id_stage](id_stage) | [tb_decoder](id_stage/tb_decoder.v)、[tb_regfile](id_stage/tb_regfile.v) | 译码真值表与非法编码、寄存器堆写入/x0/同拍旁路/同步复位 |
| [ex_stage](ex_stage) | [tb_alu](ex_stage/tb_alu.v)、[tb_branch_resolve](ex_stage/tb_branch_resolve.v)、[tb_mul_div](ex_stage/tb_mul_div.v) | 运算、分支结算、连续乘法与除法握手 |
| [mem_stage](mem_stage) | [tb_lsu_align](mem_stage/tb_lsu_align.v) | 对齐、写掩码、读数据扩展 |
| [wb_stage](wb_stage) | [tb_wb_stage](wb_stage/tb_wb_stage.v) | 写回数据选择、退休与 GPR 写使能门控 |
| [system](system) | [tb_csr_file](system/tb_csr_file.v) | CSR 读写、异常、计数器 |
| [core](core) | [tb_pipe_regs](core/tb_pipe_regs.v)、[tb_top](core/tb_top.v)、[tb_mul_pipeline](core/tb_mul_pipeline.v) | 段间寄存器、四种整核配置及乘法吞吐和前递 |
| [soc](soc) | [tb_bram](soc/tb_bram.v)、[tb_mmio](soc/tb_mmio.v)、[tb_seg_scan](soc/tb_seg_scan.v)、[tb_soc](soc/tb_soc.v)、[tb_uart](soc/tb_uart.v) | 存储器、外设、UART/FIFO 和板级演示程序 |
| [control](control) | [tb_hazard_fwd](control/tb_hazard_fwd.v) | 前递源选择、Load-Use 停顿、单端口冲突、flush/stall 优先级 |

各流水级、system、core、soc 目录见上表；全局控制由 `control/tb_hazard_fwd.v` 单独验证。ID、WB 既有独立单元测试，也在 `core/tb_top.v` 中联合验证。

## 乘法流水线和 Radix-4 除法

运行 `python scripts/run_sim.py tb_mul_div tb_hazard_fwd tb_mul_pipeline tb_top`。整核测试开启前递、M、CSR 和 BPU=2。以 `debug_wb_valid` 对齐每条退休指令的 PC、写使能、目的寄存器和写回值。100 条连续独立 MUL 的退休间隔必须始终为 1 拍，另 100 条链式 MUL 的相邻退休间隔为 2 拍。紧邻 EX 消费者应相隔 2 拍，只有 Store 写数据相关时相隔 1 拍。测试还覆盖高位乘法、相同目的寄存器、Load、除法、错误路径、x0 和停机排空。

`tb_mul_div` 逐拍检查 0、4、8、12、16 拍迭代、符号和除零边界、3D 的高位、忙时忽略请求及复位取消。`tb_mul_pipeline` 检查整核连续快速返回的退休间隔为 2 拍，普通除法按被除数幅值的有效字节数分别为 6、10、14、18 拍。紧跟所依赖的乘法时另等 1 拍。除法结果可直接前递给下一条乘法。

## 程序级回归

[内核自检和引脚级系统测试](../docs/BoardResults.md)使用 [tests/system](../tests/system)，与 18 个常规测试台分别计数。

[isa_soc.v](../tests/isa/isa_soc.v) 单独放在 tests/isa，避免 Vivado 默认发现流程在没有镜像和预期值时启动它。用 `python3 scripts/run_isa.py` 运行，详细选项见 [Programs.md](../docs/Programs.md)。`tb_soc` 始终运行默认拨码开关程序。整核 `tb_top` 在每次写入时检查 `dmem_addr` 和 `dmem_st_addr` 一致。

## 在仓库根目录运行

打开已配置 Vivado 的命令行，执行以下任意命令。测试名与组名可以混用，重复选择只运行一次。

```sh
# 查看全部测试路径，无需启动 Vivado
python scripts/run_sim.py --list

# 按目录运行
python scripts/run_sim.py ex_stage mem_stage

# 单独运行整核，或同时运行一组和一个测试台
python scripts/run_sim.py tb_top
python scripts/run_sim.py core tb_soc

# 全量回归
python scripts/run_sim.py
```

脚本在 `build/sim/` 编译所有 RTL 和测试台，只对选中的顶层执行展开和仿真。失败时依次查看 `compile.log`、`<测试名>.elab.log` 和 `<测试名>.run.log`。在 Vivado GUI 中，建工程脚本将仿真顶层设为 `tb_top`，可在 Simulation Sources 中切换。

## 新增测试台

1. 在对应子目录新建 `tb_<名称>.v`，顶层模块名与文件名一致。所有子目录中的测试台共用一个工作库，名称应唯一。
2. 成功时打印 `TB PASS`。失败时打印 `TB FAIL` 或 `TB TIMEOUT` 并结束仿真。
3. 镜像放在 [tests/mem](../tests/mem)，路径约定见 [mem_init_path.vh](../rtl/include/mem_init_path.vh)。移动测试台不改变仿真工作目录。
4. 运行 `python scripts/run_sim.py --list` 核对发现结果。已有 Vivado 工程要按[协作指南](../docs/Workflow.md)更新源文件清单。
