/* Bare-metal test environment. Keep upstream tests and scalar macros unchanged. */
#ifndef COURSE_RISCV_TEST_H
#define COURSE_RISCV_TEST_H
#define RVTEST_RV32U
#define RVTEST_RV64U RVTEST_RV32U
#define TESTNUM x3
#define RVTEST_CODE_BEGIN .section .text.start,"ax"; .globl _start; _start:
#define RVTEST_CODE_END .word 0
#define RVTEST_DATA_BEGIN .balign 16; .globl begin_signature; begin_signature:
#define RVTEST_DATA_END .balign 16; .globl end_signature; end_signature:
#define RVTEST_PASS li a0, 1; ebreak
#define RVTEST_FAIL slli a0, TESTNUM, 1; ori a0, a0, 1; addi a0, a0, 2; ebreak
#endif
