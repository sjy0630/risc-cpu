/* bench_dep.c - 数据依赖链：连续 ALU 运算，结果写入 volatile 防止优化。 */
static volatile unsigned sink;

int main(void)
{
    volatile unsigned n = 300u;
    unsigned i;
    unsigned x = 0x12345678u;

    for (i = 0; i < n; i++) {
        x = (x << 1) ^ (x >> 3) ^ i;
        x += i * 5u;
    }
    sink = x;
    return 0;
}
