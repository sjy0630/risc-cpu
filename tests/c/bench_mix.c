/* bench_mix.c - 综合计算：xorshift 生成数据，再做插入排序。 */
static volatile unsigned sink;
static unsigned data[64];

int main(void)
{
    volatile unsigned count = 64u;
    unsigned i, j, t;
    unsigned x = 0x12345678u;

    for (i = 0; i < count; i++) {
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        data[i] = x;
    }
    for (i = 1; i < count; i++) {
        t = data[i];
        j = i;
        while (j > 0u && data[j - 1u] > t) {
            data[j] = data[j - 1u];
            j--;
        }
        data[j] = t;
    }
    sink = data[0] ^ data[63];
    return 0;
}
