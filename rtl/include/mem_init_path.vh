`ifndef MEM_INIT_PATH_VH
`define MEM_INIT_PATH_VH
// 存储器初始化镜像的相对路径（禁止绝对路径，保证三人可共享）
// CWD 由 build 布局决定：综合 <proj>.runs/synth_1、GUI 仿真 <proj>.sim/sim_1/behav/xsim
`ifdef BATCH_SIM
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
  `ifdef SYNTHESIS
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
