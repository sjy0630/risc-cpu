`ifndef MEM_INIT_PATH_VH
`define MEM_INIT_PATH_VH
// 独立工程由 Vivado 分发 .mem，综合与 XSim 只需文件名。
// 仓库批处理及引用式工程沿用原来的工作目录和相对路径。
`ifdef PROJECT_MEM
  `define INIT_TEST_HEX "init_test.mem"
  `define INIT_PROG_HEX "prog.mem"
  `define INIT_BOOT_ROM "boot_rom.mem"
  `define INIT_BOOT_DMEM "boot_dmem.mem"
`elsif BATCH_SIM
  `define INIT_TEST_HEX "../../tests/mem/init_test.hex"
  `define INIT_PROG_HEX "../../tests/mem/prog.hex"
  `define INIT_BOOT_ROM "../../build/boot/boot_rom.hex"
  `define INIT_BOOT_DMEM "../../build/boot/boot_dmem.hex"
`elsif SYNTHESIS
  `define INIT_TEST_HEX "../../../../tests/mem/init_test.hex"
  `define INIT_PROG_HEX "../../../../tests/mem/prog.hex"
  `define INIT_BOOT_ROM "../../../../build/boot/boot_rom.hex"
  `define INIT_BOOT_DMEM "../../../../build/boot/boot_dmem.hex"
`else
  `define INIT_TEST_HEX "../../../../../../tests/mem/init_test.hex"
  `define INIT_PROG_HEX "../../../../../../tests/mem/prog.hex"
  `define INIT_BOOT_ROM "../../../../../../build/boot/boot_rom.hex"
  `define INIT_BOOT_DMEM "../../../../../../build/boot/boot_dmem.hex"
`endif

`ifdef CUSTOM_PROGRAM
  `ifdef PROJECT_MEM
    `define BOARD_IMEM "imem.mem"
    `define BOARD_DMEM "dmem.mem"
  `elsif SYNTHESIS
    `define BOARD_IMEM "../../../../build/program/imem.hex"
    `define BOARD_DMEM "../../../../build/program/dmem.hex"
  `else
    `define BOARD_IMEM "../../../../../../build/program/imem.hex"
    `define BOARD_DMEM "../../../../../../build/program/dmem.hex"
  `endif
`else
  `define BOARD_IMEM `INIT_PROG_HEX
  `define BOARD_DMEM ""
`endif
`endif
